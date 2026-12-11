use serde_json::Value;


fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = y - if m <= 2 { 1 } else { 0 };
    let era = if y >= 0 { y } else { y - 399 } / 400;
    let yoe = y - era * 400;
    let doy = (153 * (m + if m > 2 { -3 } else { 9 }) + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146097 + doe - 719468
}

pub(super) fn parse_timestamp_str_ms(raw: &str) -> Option<u64> {
    let s = raw.trim();
    if s.is_empty() {
        return None;
    }
    if let Ok(num) = s.parse::<u64>() {
        return Some(normalize_epoch_number(num));
    }
    if let Ok(num) = s.parse::<f64>()
        && num.is_finite()
        && num > 0.0
    {
        return Some(if num > 1e11 {
            num as u64
        } else if num > 1e9 {
            (num * 1000.0) as u64
        } else {
            num as u64
        });
    }

    // ISO-8601: YYYY-MM-DD[T ]HH:MM:SS(.frac)?(Z|[+-]HH:?MM)?
    let bytes = s.as_bytes();
    if bytes.len() < 19 {
        return None;
    }
    let sep = bytes[10];
    if bytes[4] != b'-'
        || bytes[7] != b'-'
        || (sep != b'T' && sep != b't' && sep != b' ')
        || bytes[13] != b':'
        || bytes[16] != b':'
    {
        return None;
    }

    let year: i64 = s[0..4].parse().ok()?;
    let month: i64 = s[5..7].parse().ok()?;
    let day: i64 = s[8..10].parse().ok()?;
    let hour: i64 = s[11..13].parse().ok()?;
    let min: i64 = s[14..16].parse().ok()?;
    let sec: i64 = s[17..19].parse().ok()?;
    if !(1..=12).contains(&month)
        || !(1..=31).contains(&day)
        || !(0..=23).contains(&hour)
        || !(0..=59).contains(&min)
        || !(0..=60).contains(&sec)
    {
        return None;
    }

    let mut rest = &s[19..];
    let mut millis: u64 = 0;
    if let Some(after_dot) = rest.strip_prefix('.') {
        let digits_len = after_dot
            .bytes()
            .take_while(|b| b.is_ascii_digit())
            .count();
        let frac_str = &after_dot[..digits_len];
        if !frac_str.is_empty() {
            let mut m = [b'0'; 3];
            for (idx, b) in frac_str.bytes().take(3).enumerate() {
                m[idx] = b;
            }
            millis = std::str::from_utf8(&m).ok()?.parse().ok()?;
        }
        rest = &after_dot[digits_len..];
    }

    let mut offset_secs: i64 = 0;
    if let Some(sign_byte) = rest.as_bytes().first()
        && (*sign_byte == b'+' || *sign_byte == b'-')
    {
        let sign = if *sign_byte == b'-' { -1 } else { 1 };
        let tz = &rest[1..];
        let digits: String = tz.chars().filter(|c| c.is_ascii_digit()).collect();
        if digits.len() >= 2 {
            let tz_h: i64 = digits[0..2].parse().ok()?;
            let tz_m: i64 = if digits.len() >= 4 {
                digits[2..4].parse().ok()?
            } else {
                0
            };
            offset_secs = sign * (tz_h * 3600 + tz_m * 60);
        }
    }

    let days = days_from_civil(year, month, day);
    let total_secs = days * 86_400 + hour * 3600 + min * 60 + sec - offset_secs;
    if total_secs < 0 {
        return None;
    }
    Some((total_secs as u64) * 1000 + millis)
}

fn normalize_epoch_number(n: u64) -> u64 {
    if n >= 10_000_000_000 {
        n
    } else if n >= 1_000_000_000 {
        n * 1000
    } else {
        n
    }
}

pub(super) fn parse_timestamp_value(val: &Value) -> (Option<String>, u64) {
    if let Some(s) = val.as_str() {
        let ms = parse_timestamp_str_ms(s).unwrap_or(0);
        return (Some(s.to_string()), ms);
    }
    if let Some(n) = val.as_u64() {
        let ms = normalize_epoch_number(n);
        return (Some(ms.to_string()), ms);
    }
    if let Some(n) = val.as_i64()
        && n > 0
    {
        let ms = normalize_epoch_number(n as u64);
        return (Some(ms.to_string()), ms);
    }
    (None, 0)
}

pub(super) fn extract_record_timestamp(primary: Option<&Value>, fallback: Option<&Value>) -> (Option<String>, u64) {
    for candidate in [primary, fallback].into_iter().flatten() {
        let (s, ms) = parse_timestamp_value(candidate);
        if s.is_some() || ms > 0 {
            return (s, ms);
        }
    }
    (None, 0)
}

pub(super) fn extract_explicit_duration_ms(val: &Value) -> u64 {
    for key in [
        "duration_ms",
        "durationMs",
        "elapsed_ms",
        "elapsedMs",
        "execution_time_ms",
        "duration",
    ] {
        if let Some(n) = val.get(key).and_then(Value::as_u64) {
            return n;
        }
        if let Some(f) = val.get(key).and_then(Value::as_f64)
            && f.is_finite()
            && f > 0.0
        {
            return f.round() as u64;
        }
    }
    0
}
