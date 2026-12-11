use std::env;
use std::fs::{self, File};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::thread;

fn home_dir() -> PathBuf {
    env::var_os("HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"))
}

/// Plays an alert chime asynchronously via `/usr/bin/afplay`.
/// Uses `~/.lapis/sounds/xp-orb.wav` if present for `"needs"`, otherwise
/// synthesizes a crisp glass-tap 16-bit PCM WAV in `/tmp/lapis-next-chime-<kind>.wav`.
pub fn play_chime_kind(kind: &str) {
    let safe_kind = sanitize_kind(kind);
    let xp_orb = home_dir().join(".lapis").join("sounds").join("xp-orb.wav");
    let sound_path = if safe_kind == "needs" && xp_orb.is_file() {
        xp_orb
    } else {
        let out_path = PathBuf::from(format!("/tmp/lapis-next-chime-{safe_kind}.wav"));
        if !out_path.is_file() && synthesize_chime_wav(&safe_kind, &out_path).is_err() {
            return;
        }
        out_path
    };

    let afplay = Path::new("/usr/bin/afplay");
    if !afplay.is_file() {
        return;
    }

    thread::spawn(move || {
        if let Ok(mut child) = Command::new(afplay)
            .arg(&sound_path)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
        {
            let _ = child.wait();
        }
    });
}

fn sanitize_kind(kind: &str) -> String {
    let clean: String = kind
        .trim()
        .to_ascii_lowercase()
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '_')
        .collect();
    if clean.is_empty() {
        "needs".to_string()
    } else {
        clean
    }
}

/// Pure-Rust 16-bit mono 44.1 kHz PCM WAV synthesizer for glass-tap chimes.
pub fn synthesize_chime_wav(kind: &str, out_path: &Path) -> Result<(), String> {
    const SAMPLE_RATE: u32 = 44_100;
    const TOTAL_MS: usize = 240;
    const TOTAL_SAMPLES: usize = (SAMPLE_RATE as usize * TOTAL_MS) / 1000;

    // Rising E6 -> A6 for "needs", softer falling A5 -> E5 for "finished".
    let (f1, f2, gain) = if kind == "needs" {
        (1318.51_f64, 1760.0_f64, 0.34_f64)
    } else {
        (880.0_f64, 659.25_f64, 0.24_f64)
    };

    let split = TOTAL_SAMPLES / 2;
    let attack = (SAMPLE_RATE as usize * 4) / 1000; // 4 ms crisp attack
    let mut pcm_bytes = Vec::with_capacity(44 + TOTAL_SAMPLES * 2);

    let data_len = (TOTAL_SAMPLES * 2) as u32;
    let riff_len = 36u32 + data_len;
    pcm_bytes.extend_from_slice(b"RIFF");
    pcm_bytes.extend_from_slice(&riff_len.to_le_bytes());
    pcm_bytes.extend_from_slice(b"WAVE");
    pcm_bytes.extend_from_slice(b"fmt ");
    pcm_bytes.extend_from_slice(&16u32.to_le_bytes()); // PCM chunk size
    pcm_bytes.extend_from_slice(&1u16.to_le_bytes()); // PCM format = 1
    pcm_bytes.extend_from_slice(&1u16.to_le_bytes()); // Mono
    pcm_bytes.extend_from_slice(&SAMPLE_RATE.to_le_bytes());
    pcm_bytes.extend_from_slice(&(SAMPLE_RATE * 2).to_le_bytes()); // Byte rate
    pcm_bytes.extend_from_slice(&2u16.to_le_bytes()); // Block align
    pcm_bytes.extend_from_slice(&16u16.to_le_bytes()); // Bits per sample
    pcm_bytes.extend_from_slice(b"data");
    pcm_bytes.extend_from_slice(&data_len.to_le_bytes());

    let tau = std::f64::consts::TAU;
    for i in 0..TOTAL_SAMPLES {
        let (freq, local_i, note_len) = if i < split {
            (f1, i, split)
        } else {
            (f2, i - split, TOTAL_SAMPLES - split)
        };
        let t_note = local_i as f64 / SAMPLE_RATE as f64;
        let env_att = if local_i < attack {
            local_i as f64 / attack.max(1) as f64
        } else {
            1.0
        };
        let norm_pos = local_i as f64 / note_len.max(1) as f64;
        let env_dec = (-5.5 * norm_pos).exp();
        let envelope = env_att * env_dec;

        // Fundamental + gentle 2x glass harmonic
        let wave = 0.85 * (tau * freq * t_note).sin() + 0.15 * (tau * freq * 2.0 * t_note).sin();
        let sample = (wave * envelope * gain * i16::MAX as f64)
            .clamp(i16::MIN as f64, i16::MAX as f64) as i16;
        pcm_bytes.extend_from_slice(&sample.to_le_bytes());
    }

    if let Some(parent) = out_path.parent()
        && !parent.as_os_str().is_empty()
    {
        fs::create_dir_all(parent)
            .map_err(|e| format!("create chime dir {}: {e}", parent.display()))?;
    }
    let mut file = File::create(out_path)
        .map_err(|e| format!("create chime {}: {e}", out_path.display()))?;
    file.write_all(&pcm_bytes)
        .map_err(|e| format!("write chime {}: {e}", out_path.display()))?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::process;

    #[test]
    fn synthesizes_valid_16bit_pcm_wav_chimes() {
        let dir = env::temp_dir();
        let needs_wav = dir.join(format!("lapisd_test_needs_{}.wav", process::id()));
        let finished_wav = dir.join(format!("lapisd_test_finished_{}.wav", process::id()));

        synthesize_chime_wav("needs", &needs_wav).unwrap();
        synthesize_chime_wav("finished", &finished_wav).unwrap();

        let bytes = fs::read(&needs_wav).unwrap();
        assert_eq!(&bytes[0..4], b"RIFF");
        assert_eq!(&bytes[8..12], b"WAVE");
        assert_eq!(&bytes[12..16], b"fmt ");
        assert_eq!(&bytes[36..40], b"data");
        assert!(bytes.len() > 44);
        assert!(bytes[44..].iter().any(|&b| b != 0));

        let fin_bytes = fs::read(&finished_wav).unwrap();
        assert_ne!(bytes, fin_bytes);

        let _ = fs::remove_file(&needs_wav);
        let _ = fs::remove_file(&finished_wav);
    }


    #[test]
    fn sanitize_and_play_helper_exist() {
        assert_eq!(sanitize_kind("Needs!!"), "needs");
        assert_eq!(sanitize_kind("   "), "needs");
        let _fn_ptr: fn(&str) = play_chime_kind;
    }
}
