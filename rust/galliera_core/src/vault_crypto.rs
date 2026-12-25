use std::fs::{self, File};
use std::io::{self, BufReader, BufWriter, Read, Write};
use std::path::Path;
use std::sync::atomic::{AtomicBool, AtomicI32, AtomicU32, Ordering};

use chacha20poly1305::aead::{AeadInPlace, KeyInit};
use chacha20poly1305::ChaCha20Poly1305;
use zeroize::Zeroize;

/// Magic header format file terenkripsi Galliera Vault (`GLV1`).
pub const MAGIC: [u8; 4] = *b"GLV1";
pub const FORMAT_VERSION: u8 = 1;
pub const FLAGS_V1: u8 = 0;

/// Ukuran header biner tetap (24 byte):
/// `[0..4]` magic (`GLV1`), `[4]` version (`1`), `[5]` flags (`0`),
/// `[6..8]` reserved (`0, 0`), `[8..12]` chunk_size (u32 LE),
/// `[12..24]` base_nonce (12 byte CSPRNG).
pub const HEADER_LEN: usize = 24;
pub const TAG_LEN: usize = 16;
pub const KEY_LEN: usize = 32;
pub const NONCE_LEN: usize = 12;

/// Ukuran chunk default (256 KiB).
pub const DEFAULT_CHUNK_SIZE: u32 = 256 * 1024;
pub const MIN_CHUNK_SIZE: u32 = 4 * 1024;
pub const MAX_CHUNK_SIZE: u32 = 4 * 1024 * 1024;

/// Kode return FFI standar `galliera_core_vault_*`.
pub const VAULT_OK: i32 = 1;
pub const VAULT_CANCELLED: i32 = 0;
pub const VAULT_ERR_ARGS: i32 = -1;
pub const VAULT_ERR_IO: i32 = -2;
pub const VAULT_ERR_FORMAT: i32 = -3;
pub const VAULT_ERR_AUTH: i32 = -4;

const JOB_SLOTS: usize = 8;

struct JobSlot {
    job_id: AtomicU32,
    progress: AtomicI32,
    cancelled: AtomicBool,
}

impl JobSlot {
    const fn new() -> Self {
        Self {
            job_id: AtomicU32::new(0),
            progress: AtomicI32::new(0),
            cancelled: AtomicBool::new(false),
        }
    }
}

static JOB_SLOTS_TABLE: [JobSlot; JOB_SLOTS] = [
    JobSlot::new(),
    JobSlot::new(),
    JobSlot::new(),
    JobSlot::new(),
    JobSlot::new(),
    JobSlot::new(),
    JobSlot::new(),
    JobSlot::new(),
];

#[inline]
fn slot_for(job_id: u32) -> &'static JobSlot {
    &JOB_SLOTS_TABLE[(job_id as usize) % JOB_SLOTS]
}

fn begin_job(job_id: u32) -> bool {
    if job_id == 0 {
        return true;
    }
    let slot = slot_for(job_id);
    if slot.job_id.load(Ordering::Acquire) == job_id && slot.cancelled.load(Ordering::Acquire) {
        return false;
    }
    slot.job_id.store(job_id, Ordering::Release);
    slot.progress.store(0, Ordering::Release);
    slot.cancelled.store(false, Ordering::Release);
    true
}

#[inline]
fn is_cancelled(job_id: u32) -> bool {
    if job_id == 0 {
        return false;
    }
    let slot = slot_for(job_id);
    slot.job_id.load(Ordering::Acquire) == job_id && slot.cancelled.load(Ordering::Acquire)
}

#[inline]
fn set_progress(job_id: u32, permille: i32) {
    if job_id == 0 {
        return;
    }
    let slot = slot_for(job_id);
    if slot.job_id.load(Ordering::Acquire) == job_id {
        slot.progress
            .store(permille.clamp(0, 1000), Ordering::Release);
    }
}

/// Catat pembatalan untuk `job_id` (aman dipanggil bahkan sebelum worker mulai).
pub fn cancel_vault_job(job_id: u32) {
    if job_id == 0 {
        return;
    }
    let slot = slot_for(job_id);
    slot.job_id.store(job_id, Ordering::Release);
    slot.cancelled.store(true, Ordering::Release);
}

/// Progres job `job_id` dalam skala permil `0..=1000`.
pub fn get_vault_progress(job_id: u32) -> i32 {
    if job_id == 0 {
        return 0;
    }
    let slot = slot_for(job_id);
    if slot.job_id.load(Ordering::Acquire) == job_id {
        slot.progress.load(Ordering::Acquire)
    } else {
        0
    }
}

/// Susun header biner `GLV1` sepanjang 24 byte.
pub fn build_header(chunk_size: u32, base_nonce: &[u8; NONCE_LEN]) -> [u8; HEADER_LEN] {
    let mut header = [0u8; HEADER_LEN];
    header[0..4].copy_from_slice(&MAGIC);
    header[4] = FORMAT_VERSION;
    header[5] = FLAGS_V1;
    header[6] = 0;
    header[7] = 0;
    header[8..12].copy_from_slice(&chunk_size.to_le_bytes());
    header[12..24].copy_from_slice(base_nonce);
    header
}

/// Validasi dan parse header biner `GLV1` sepanjang 24 byte.
pub fn parse_header(header: &[u8; HEADER_LEN]) -> Option<(u32, [u8; NONCE_LEN])> {
    if header[0..4] != MAGIC {
        return None;
    }
    if header[4] != FORMAT_VERSION || header[5] != FLAGS_V1 || header[6] != 0 || header[7] != 0 {
        return None;
    }
    let chunk_size = u32::from_le_bytes([header[8], header[9], header[10], header[11]]);
    if !(MIN_CHUNK_SIZE..=MAX_CHUNK_SIZE).contains(&chunk_size) {
        return None;
    }
    let mut base_nonce = [0u8; NONCE_LEN];
    base_nonce.copy_from_slice(&header[12..24]);
    Some((chunk_size, base_nonce))
}

/// Turunkan nonce unik per chunk (pola TLS 1.3 RFC 8446 §5.3:
/// XOR `chunk_index` little-endian ke 8 byte terakhir `base_nonce`).
#[inline]
pub fn derive_chunk_nonce(base_nonce: &[u8; NONCE_LEN], chunk_index: u64) -> [u8; NONCE_LEN] {
    let mut nonce = *base_nonce;
    let idx_bytes = chunk_index.to_le_bytes();
    for i in 0..8 {
        nonce[4 + i] ^= idx_bytes[i];
    }
    nonce
}

/// Bangun AAD (33 byte) yang mengikat seluruh header, urutan chunk,
/// dan penanda chunk terakhir untuk mencegah *truncation* & *reordering*.
#[inline]
pub fn build_chunk_aad(header: &[u8; HEADER_LEN], chunk_index: u64, is_final: bool) -> [u8; 33] {
    let mut aad = [0u8; 33];
    aad[0..24].copy_from_slice(header);
    aad[24..32].copy_from_slice(&chunk_index.to_le_bytes());
    aad[32] = if is_final { 1 } else { 0 };
    aad
}

/// Baca hingga `buf.len()` byte, mengulang saat `Interrupted` sampai penuh atau EOF.
fn read_up_to<R: Read>(reader: &mut R, buf: &mut [u8]) -> io::Result<usize> {
    let mut total = 0usize;
    while total < buf.len() {
        match reader.read(&mut buf[total..]) {
            Ok(0) => break,
            Ok(n) => total += n,
            Err(ref e) if e.kind() == io::ErrorKind::Interrupted => continue,
            Err(e) => return Err(e),
        }
    }
    Ok(total)
}

/// Enkripsi file secara *chunked streaming* (`ChaCha20-Poly1305`) dengan RAM
/// konstan. File output parsial otomatis dihapus jika terjadi batal/error.
pub fn encrypt_file_inner(
    job_id: u32,
    input_path: &str,
    output_path: &str,
    key: &[u8; KEY_LEN],
    requested_chunk_size: u32,
) -> i32 {
    if input_path.is_empty() || output_path.is_empty() {
        return VAULT_ERR_ARGS;
    }
    let chunk_size_u32 = if requested_chunk_size == 0 {
        DEFAULT_CHUNK_SIZE
    } else {
        requested_chunk_size
    };
    if !(MIN_CHUNK_SIZE..=MAX_CHUNK_SIZE).contains(&chunk_size_u32) {
        return VAULT_ERR_ARGS;
    }
    let chunk_size = chunk_size_u32 as usize;

    if !begin_job(job_id) {
        return VAULT_CANCELLED;
    }

    let mut key_copy = *key;
    let cipher = ChaCha20Poly1305::new((&key_copy).into());
    key_copy.zeroize();

    let mut base_nonce = [0u8; NONCE_LEN];
    if getrandom::getrandom(&mut base_nonce).is_err() {
        base_nonce.zeroize();
        return VAULT_ERR_IO;
    }
    let header = build_header(chunk_size_u32, &base_nonce);

    let in_file = match File::open(input_path) {
        Ok(f) => f,
        Err(_) => {
            base_nonce.zeroize();
            return VAULT_ERR_IO;
        }
    };
    let total_plain = in_file.metadata().map(|m| m.len()).unwrap_or(0);
    let mut reader = BufReader::with_capacity(chunk_size.min(256 * 1024), in_file);

    let out = Path::new(output_path);
    if let Some(parent) = out.parent() {
        if !parent.as_os_str().is_empty() && fs::create_dir_all(parent).is_err() {
            base_nonce.zeroize();
            return VAULT_ERR_IO;
        }
    }
    let tmp_path = format!("{output_path}.tmp");

    let mut read_buf = vec![0u8; chunk_size + 1];
    let mut work_buf = Vec::with_capacity(chunk_size + TAG_LEN);

    let code = (|| -> i32 {
        let out_file = match File::create(&tmp_path) {
            Ok(f) => f,
            Err(_) => return VAULT_ERR_IO,
        };
        let mut writer = BufWriter::with_capacity(chunk_size.min(256 * 1024), out_file);
        if writer.write_all(&header).is_err() {
            return VAULT_ERR_IO;
        }

        let mut filled = match read_up_to(&mut reader, &mut read_buf) {
            Ok(n) => n,
            Err(_) => return VAULT_ERR_IO,
        };
        let mut processed: u64 = 0;
        let mut chunk_index: u64 = 0;

        loop {
            if is_cancelled(job_id) {
                return VAULT_CANCELLED;
            }
            let is_final = filled <= chunk_size;
            let plain_len = if is_final { filled } else { chunk_size };

            work_buf.clear();
            work_buf.extend_from_slice(&read_buf[..plain_len]);

            let nonce = derive_chunk_nonce(&base_nonce, chunk_index);
            let aad = build_chunk_aad(&header, chunk_index, is_final);
            if cipher
                .encrypt_in_place((&nonce).into(), &aad, &mut work_buf)
                .is_err()
            {
                return VAULT_ERR_AUTH;
            }
            if writer.write_all(&work_buf).is_err() {
                return VAULT_ERR_IO;
            }

            processed += plain_len as u64;
            if is_final {
                set_progress(job_id, 1000);
                break;
            }

            if total_plain > 0 {
                let permille = ((processed * 1000) / total_plain).min(999) as i32;
                set_progress(job_id, permille);
            }

            // Geser 1 byte lookahead ke awal buffer lalu baca sisa chunk berikutnya.
            read_buf[0] = read_buf[chunk_size];
            let more = match read_up_to(&mut reader, &mut read_buf[1..]) {
                Ok(n) => n,
                Err(_) => return VAULT_ERR_IO,
            };
            filled = 1 + more;
            chunk_index += 1;
        }

        if writer.flush().is_err() {
            return VAULT_ERR_IO;
        }
        VAULT_OK
    })();

    read_buf.zeroize();
    work_buf.zeroize();
    base_nonce.zeroize();

    if code != VAULT_OK || is_cancelled(job_id) {
        let _ = fs::remove_file(&tmp_path);
        return if is_cancelled(job_id) {
            VAULT_CANCELLED
        } else {
            code
        };
    }

    if fs::rename(&tmp_path, out).is_err() {
        let _ = fs::remove_file(&tmp_path);
        return VAULT_ERR_IO;
    }
    set_progress(job_id, 1000);
    VAULT_OK
}

/// Dekripsi file `GLV1` secara *chunked streaming* (`ChaCha20-Poly1305`)
/// dengan validasi header, urutan chunk, dan *finality* AAD.
/// File output parsial otomatis dihapus jika kunci salah, file rusak, atau dibatalkan.
pub fn decrypt_file_inner(
    job_id: u32,
    input_path: &str,
    output_path: &str,
    key: &[u8; KEY_LEN],
) -> i32 {
    if input_path.is_empty() || output_path.is_empty() {
        return VAULT_ERR_ARGS;
    }
    if !begin_job(job_id) {
        return VAULT_CANCELLED;
    }

    let mut key_copy = *key;
    let cipher = ChaCha20Poly1305::new((&key_copy).into());
    key_copy.zeroize();

    let in_file = match File::open(input_path) {
        Ok(f) => f,
        Err(_) => return VAULT_ERR_IO,
    };
    let total_enc = in_file.metadata().map(|m| m.len()).unwrap_or(0);
    if total_enc < (HEADER_LEN + TAG_LEN) as u64 {
        return VAULT_ERR_FORMAT;
    }
    let mut reader = BufReader::with_capacity(256 * 1024, in_file);

    let mut header = [0u8; HEADER_LEN];
    if reader.read_exact(&mut header).is_err() {
        return VAULT_ERR_FORMAT;
    }
    let (chunk_size_u32, mut base_nonce) = match parse_header(&header) {
        Some(v) => v,
        None => return VAULT_ERR_FORMAT,
    };
    let chunk_size = chunk_size_u32 as usize;
    let enc_chunk_max = chunk_size + TAG_LEN;

    let out = Path::new(output_path);
    if let Some(parent) = out.parent() {
        if !parent.as_os_str().is_empty() && fs::create_dir_all(parent).is_err() {
            base_nonce.zeroize();
            return VAULT_ERR_IO;
        }
    }
    let tmp_path = format!("{output_path}.tmp");

    let mut enc_buf = vec![0u8; enc_chunk_max + 1];
    let mut work_buf = Vec::with_capacity(enc_chunk_max);

    let code = (|| -> i32 {
        let out_file = match File::create(&tmp_path) {
            Ok(f) => f,
            Err(_) => return VAULT_ERR_IO,
        };
        let mut writer = BufWriter::with_capacity(chunk_size.min(256 * 1024), out_file);

        let mut filled = match read_up_to(&mut reader, &mut enc_buf) {
            Ok(n) => n,
            Err(_) => return VAULT_ERR_IO,
        };
        if filled < TAG_LEN {
            return VAULT_ERR_AUTH;
        }

        let mut processed: u64 = HEADER_LEN as u64;
        let mut chunk_index: u64 = 0;

        loop {
            if is_cancelled(job_id) {
                return VAULT_CANCELLED;
            }
            let is_final = filled <= enc_chunk_max;
            let enc_len = if is_final { filled } else { enc_chunk_max };
            if enc_len < TAG_LEN {
                return VAULT_ERR_AUTH;
            }

            work_buf.clear();
            work_buf.extend_from_slice(&enc_buf[..enc_len]);

            let nonce = derive_chunk_nonce(&base_nonce, chunk_index);
            let aad = build_chunk_aad(&header, chunk_index, is_final);
            if cipher
                .decrypt_in_place((&nonce).into(), &aad, &mut work_buf)
                .is_err()
            {
                return VAULT_ERR_AUTH;
            }
            if writer.write_all(&work_buf).is_err() {
                return VAULT_ERR_IO;
            }

            processed += enc_len as u64;
            if is_final {
                set_progress(job_id, 1000);
                break;
            }

            if total_enc > 0 {
                let permille = ((processed * 1000) / total_enc).min(999) as i32;
                set_progress(job_id, permille);
            }

            // Geser 1 byte lookahead ke awal buffer lalu baca sisa chunk berikutnya.
            enc_buf[0] = enc_buf[enc_chunk_max];
            let more = match read_up_to(&mut reader, &mut enc_buf[1..]) {
                Ok(n) => n,
                Err(_) => return VAULT_ERR_IO,
            };
            filled = 1 + more;
            chunk_index += 1;
        }

        if writer.flush().is_err() {
            return VAULT_ERR_IO;
        }
        VAULT_OK
    })();

    enc_buf.zeroize();
    work_buf.zeroize();
    base_nonce.zeroize();

    if code != VAULT_OK || is_cancelled(job_id) {
        let _ = fs::remove_file(&tmp_path);
        return if is_cancelled(job_id) {
            VAULT_CANCELLED
        } else {
            code
        };
    }

    if fs::rename(&tmp_path, out).is_err() {
        let _ = fs::remove_file(&tmp_path);
        return VAULT_ERR_IO;
    }
    set_progress(job_id, 1000);
    VAULT_OK
}

/// Derivasi kunci 32 byte dari PIN pengguna memakai `PBKDF2-HMAC-SHA256`.
pub fn derive_pin_key_pbkdf2(
    pin: &[u8],
    salt: &[u8],
    iterations: u32,
    out_key: &mut [u8; KEY_LEN],
) -> bool {
    if pin.is_empty() || salt.len() < 8 {
        return false;
    }
    let safe_iters = iterations.clamp(10_000, 2_000_000);
    pbkdf2::pbkdf2_hmac::<sha2::Sha256>(pin, salt, safe_iters, out_key);
    true
}

/// Isi buffer dengan byte acak kriptografis (`getrandom`).
pub fn fill_random_bytes(out: &mut [u8]) -> bool {
    if out.is_empty() {
        return false;
    }
    getrandom::getrandom(out).is_ok()
}
