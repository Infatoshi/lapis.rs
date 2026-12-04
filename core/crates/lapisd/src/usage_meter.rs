use lapis_core::{
    DailyUsageDto, ModelUsageDto, ProviderUsageDto, UsageSummaryDto, normalize_model_display,
};
use serde_json::Value;
use std::collections::HashMap;
use std::env;
use std::fs::{self, File};
use std::io::{Read, Seek, SeekFrom, Write};
use std::mem::MaybeUninit;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::thread;
use std::time::{SystemTime, UNIX_EPOCH};

const THIRTY_DAYS_SECS: u64 = 30 * 86_400;
const MAX_CANDIDATES_PER_PROVIDER: usize = 120;
const BOUNDED_TAIL_BYTES: u64 = 192 * 1024;
const CODEX_HEAD_BYTES: usize = 16 * 1024;
const CODEX_TAIL_BYTES: u64 = 64 * 1024;
const MIN_FILE_BYTES: u64 = 20;

#[derive(Debug, Clone)]
pub struct UsageRoots {
    pub claude_projects_dir: PathBuf,
    pub codex_sessions_dir: PathBuf,
    pub agy_brain_dir: PathBuf,
}

impl UsageRoots {
    pub fn default_local() -> Self {
        let home = home_dir();
        Self {
            claude_projects_dir: home.join(".claude").join("projects"),
            codex_sessions_dir: home.join(".codex").join("sessions"),
            agy_brain_dir: home
                .join(".gemini")
                .join("antigravity-cli")
                .join("brain"),
        }
    }
}

#[derive(Debug, Clone)]
struct UsageCandidate {
    provider: &'static str,
    path: PathBuf,
    mtime_secs: i64,
    size: u64,
}

#[derive(Default)]
struct FileUsageResult {
    provider: &'static str,
    daily_tokens: HashMap<String, u64>,
    model_tokens: HashMap<String, u64>,
    had_usage: bool,
}

fn home_dir() -> PathBuf {
    env::var_os("HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"))
}

fn current_epoch_secs_and_ms() -> (i64, u64) {
    let dur = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default();
    (dur.as_secs() as i64, dur.as_millis() as u64)
}

/// Computes local 30-day token usage summary across Claude, Codex, and Antigravity.
pub fn compute_usage_summary() -> UsageSummaryDto {
    let roots = UsageRoots::default_local();
    let (now_secs, now_ms) = current_epoch_secs_and_ms();
    compute_usage_summary_in_roots(&roots, now_secs, now_ms)
}

pub fn compute_usage_summary_in_roots(
    roots: &UsageRoots,
    now_secs: i64,
    now_ms: u64,
) -> UsageSummaryDto {
    let cutoff_secs = now_secs - THIRTY_DAYS_SECS as i64;
    let day_keys = last_30_local_days(now_secs);
    let today_key = day_keys.last().cloned().unwrap_or_default();

    let (claude_cands, codex_cands, agy_cands) = thread::scope(|scope| {
        let h_claude = scope.spawn(|| {
            let mut v = Vec::new();
            collect_claude_candidates(&roots.claude_projects_dir, cutoff_secs, &mut v);
            sort_and_cap_candidates(&mut v, MAX_CANDIDATES_PER_PROVIDER);
            v
        });
        let h_codex = scope.spawn(|| {
            let mut v = Vec::new();
            collect_codex_candidates(&roots.codex_sessions_dir, 0, cutoff_secs, &mut v);
            sort_and_cap_candidates(&mut v, MAX_CANDIDATES_PER_PROVIDER);
            v
        });
        let h_agy = scope.spawn(|| {
            let mut v = Vec::new();
            collect_agy_candidates(&roots.agy_brain_dir, cutoff_secs, &mut v);
            sort_and_cap_candidates(&mut v, MAX_CANDIDATES_PER_PROVIDER);
            v
        });
        (
            h_claude.join().unwrap_or_default(),
            h_codex.join().unwrap_or_default(),
            h_agy.join().unwrap_or_default(),
        )
    });

    let mut all_cands = Vec::with_capacity(claude_cands.len() + codex_cands.len() + agy_cands.len());
    all_cands.extend(claude_cands);
    all_cands.extend(codex_cands);
    all_cands.extend(agy_cands);

    let results = scan_candidates_parallel(&all_cands);

    let mut daily_map: HashMap<String, u64> = day_keys.iter().map(|d| (d.clone(), 0)).collect();
    let mut provider_today: HashMap<&'static str, u64> = HashMap::new();
    let mut provider_month: HashMap<&'static str, u64> = HashMap::new();
    let mut provider_sessions: HashMap<&'static str, u32> = HashMap::new();
    let mut provider_models: HashMap<&'static str, HashMap<String, u64>> = HashMap::new();

    for res in results {
        if !res.had_usage {
            continue;
        }
        let mut file_in_window = false;
        for (date, tokens) in &res.daily_tokens {
            if let Some(day_total) = daily_map.get_mut(date) {
                *day_total = day_total.saturating_add(*tokens);
                *provider_month.entry(res.provider).or_insert(0) += *tokens;
                if date == &today_key {
                    *provider_today.entry(res.provider).or_insert(0) += *tokens;
                }
                file_in_window = true;
            }
        }
        if file_in_window {
            *provider_sessions.entry(res.provider).or_insert(0) += 1;
            let model_map = provider_models.entry(res.provider).or_default();
            for (model, tokens) in res.model_tokens {
                *model_map.entry(model).or_insert(0) += tokens;
            }
        }
    }

    let daily: Vec<DailyUsageDto> = day_keys
        .into_iter()
        .map(|date| {
            let tokens = daily_map.get(&date).copied().unwrap_or(0);
            DailyUsageDto { date, tokens }
        })
        .collect();

    let today_tokens = daily.last().map(|d| d.tokens).unwrap_or(0);
    let month_tokens = daily.iter().fold(0u64, |acc, d| acc.saturating_add(d.tokens));

    let mut providers: Vec<ProviderUsageDto> = ["claude", "codex", "agy"]
        .into_iter()
        .filter_map(|prov| {
            let sessions_count = provider_sessions.get(prov).copied().unwrap_or(0);
            let p_month = provider_month.get(prov).copied().unwrap_or(0);
            if sessions_count == 0 && p_month == 0 {
                return None;
            }
            let p_today = provider_today.get(prov).copied().unwrap_or(0);
            let mut models: Vec<ModelUsageDto> = provider_models
                .remove(prov)
                .unwrap_or_default()
                .into_iter()
                .map(|(model, tokens)| ModelUsageDto { model, tokens })
                .collect();
            models.sort_by(|a, b| b.tokens.cmp(&a.tokens).then_with(|| a.model.cmp(&b.model)));
            models.truncate(4);

            Some(ProviderUsageDto {
                provider: prov.to_string(),
                today_tokens: p_today,
                month_tokens: p_month,
                sessions_count,
                top_models: models,
            })
        })
        .collect();

    providers.sort_by(|a, b| {
        b.month_tokens
            .cmp(&a.month_tokens)
            .then_with(|| a.provider.cmp(&b.provider))
    });

    UsageSummaryDto {
        today_tokens,
        month_tokens,
        daily,
        providers,
        updated_at_ms: now_ms,
    }
}

fn sort_and_cap_candidates(cands: &mut Vec<UsageCandidate>, cap: usize) {
    cands.sort_by(|a, b| b.mtime_secs.cmp(&a.mtime_secs).then_with(|| a.path.cmp(&b.path)));
    cands.truncate(cap);
}

fn scan_candidates_parallel(cands: &[UsageCandidate]) -> Vec<FileUsageResult> {
    if cands.is_empty() {
        return Vec::new();
    }
    let worker_count = thread::available_parallelism()
        .map(|n| n.get().min(4))
        .unwrap_or(2)
        .min(cands.len());
    let chunk_size = cands.len().div_ceil(worker_count);

    thread::scope(|scope| {
        let handles: Vec<_> = cands
            .chunks(chunk_size)
            .map(|chunk| {
                scope.spawn(move || {
                    chunk
                        .iter()
                        .map(scan_single_candidate)
                        .collect::<Vec<_>>()
                })
            })
            .collect();

        let mut out = Vec::with_capacity(cands.len());
        for handle in handles {
            if let Ok(part) = handle.join() {
                out.extend(part);
            }
        }
        out
    })
}

fn modified_secs(meta: &fs::Metadata) -> i64 {
    meta.modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

fn collect_claude_candidates(dir: &Path, cutoff_secs: i64, out: &mut Vec<UsageCandidate>) {
    let Ok(projects) = fs::read_dir(dir) else {
        return;
    };
    for proj in projects.flatten() {
        let proj_path = proj.path();
        if !proj_path.is_dir() {
            continue;
        }
        let Ok(files) = fs::read_dir(&proj_path) else {
            continue;
        };
        for file in files.flatten() {
            let path = file.path();
            if path.extension().and_then(|e| e.to_str()) != Some("jsonl") {
                continue;
            }
            if !file.file_type().map(|t| t.is_file()).unwrap_or(true) {
                continue;
            }
            let Ok(meta) = file.metadata() else {
                continue;
            };
            let mtime = modified_secs(&meta);
            if meta.is_file() && meta.len() >= MIN_FILE_BYTES && mtime >= cutoff_secs {
                out.push(UsageCandidate {
                    provider: "claude",
                    path,
                    mtime_secs: mtime,
                    size: meta.len(),
                });
            }
        }
    }
}

fn collect_codex_candidates(
    dir: &Path,
    depth: usize,
    cutoff_secs: i64,
    out: &mut Vec<UsageCandidate>,
) {
    if depth > 4 {
        return;
    }
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        let Ok(meta) = entry.metadata() else {
            continue;
        };
        if meta.is_dir() {
            collect_codex_candidates(&path, depth + 1, cutoff_secs, out);
        } else if meta.is_file() && meta.len() >= MIN_FILE_BYTES {
            let name = path.file_name().and_then(|n| n.to_str()).unwrap_or("");
            let mtime = modified_secs(&meta);
            if name.starts_with("rollout-") && name.ends_with(".jsonl") && mtime >= cutoff_secs {
                out.push(UsageCandidate {
                    provider: "codex",
                    path,
                    mtime_secs: mtime,
                    size: meta.len(),
                });
            }
        }
    }
}

fn collect_agy_candidates(brain_dir: &Path, cutoff_secs: i64, out: &mut Vec<UsageCandidate>) {
    let Ok(brains) = fs::read_dir(brain_dir) else {
        return;
    };
    for entry in brains.flatten() {
        let brain_path = entry.path();
        if !brain_path.is_dir() {
            continue;
        }
        let transcript = brain_path
            .join(".system_generated")
            .join("logs")
            .join("transcript.jsonl");
        let Ok(meta) = fs::metadata(&transcript) else {
            continue;
        };
        let mtime = modified_secs(&meta);
        if meta.is_file() && meta.len() >= MIN_FILE_BYTES && mtime >= cutoff_secs {
            out.push(UsageCandidate {
                provider: "agy",
                path: transcript,
                mtime_secs: mtime,
                size: meta.len(),
            });
        }
    }
}

fn read_bounded_tail(path: &Path, size: u64, max_bytes: u64) -> Option<String> {
    let mut file = File::open(path).ok()?;
    let start = size.saturating_sub(max_bytes);
    if start > 0 {
        file.seek(SeekFrom::Start(start)).ok()?;
    }
    let mut buf = Vec::with_capacity((size - start) as usize);
    file.read_to_end(&mut buf).ok()?;
    let mut text = String::from_utf8_lossy(&buf).into_owned();
    if start > 0 {
        if let Some(nl) = text.find('\n') {
            text.drain(..=nl);
        } else {
            text.clear();
        }
    }
    Some(text)
}

fn read_head_sample(path: &Path, max_bytes: usize) -> String {
    let Ok(mut file) = File::open(path) else {
        return String::new();
    };
    let mut buf = vec![0u8; max_bytes];
    let Ok(n) = file.read(&mut buf) else {
        return String::new();
    };
    buf.truncate(n);
    String::from_utf8_lossy(&buf).into_owned()
}

fn scan_single_candidate(cand: &UsageCandidate) -> FileUsageResult {
    let fallback_date = format_local_date(cand.mtime_secs);
    match cand.provider {
        "claude" => scan_claude_file(cand, &fallback_date),
        "codex" => scan_codex_file(cand, &fallback_date),
        _ => scan_agy_file(cand, &fallback_date),
    }
}

fn scan_claude_file(cand: &UsageCandidate, fallback_date: &str) -> FileUsageResult {
    let mut res = FileUsageResult {
        provider: "claude",
        ..Default::default()
    };
    let Some(text) = read_bounded_tail(&cand.path, cand.size, BOUNDED_TAIL_BYTES) else {
        return res;
    };

    // Deduplicate streaming blocks emitted with the same `message.id`.
    let mut per_msg: HashMap<String, (String, String, u64)> = HashMap::new();
    for (idx, line) in text.lines().enumerate() {
        let trimmed = line.trim();
        if trimmed.is_empty() || !trimmed.starts_with('{') || !trimmed.contains("\"usage\"") {
            continue;
        }
        let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
            continue;
        };
        let Some(usage) = val
            .get("message")
            .and_then(|m| m.get("usage"))
            .or_else(|| val.get("usage"))
        else {
            continue;
        };
        let input = usage.get("input_tokens").and_then(Value::as_u64).unwrap_or(0);
        let cache_create = usage
            .get("cache_creation_input_tokens")
            .and_then(Value::as_u64)
            .unwrap_or(0);
        let cache_read = usage
            .get("cache_read_input_tokens")
            .and_then(Value::as_u64)
            .unwrap_or(0);
        let output = usage
            .get("output_tokens")
            .and_then(Value::as_u64)
            .unwrap_or(0);
        let total = input + cache_create + cache_read + output;
        if total == 0 {
            continue;
        }

        let raw_model = val
            .get("message")
            .and_then(|m| m.get("model"))
            .or_else(|| val.get("model"))
            .and_then(Value::as_str)
            .unwrap_or("");
        let model = display_model_name(raw_model);
        let date = val
            .get("timestamp")
            .and_then(Value::as_str)
            .and_then(parse_iso_to_local_date)
            .unwrap_or_else(|| fallback_date.to_string());
        let msg_key = val
            .get("message")
            .and_then(|m| m.get("id"))
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
            .map(String::from)
            .unwrap_or_else(|| format!("line:{idx}"));

        per_msg.insert(msg_key, (date, model, total));
    }

    for (_, (date, model, tokens)) in per_msg {
        res.had_usage = true;
        *res.daily_tokens.entry(date).or_insert(0) += tokens;
        *res.model_tokens.entry(model).or_insert(0) += tokens;
    }
    res
}

fn scan_agy_file(cand: &UsageCandidate, fallback_date: &str) -> FileUsageResult {
    let mut res = FileUsageResult {
        provider: "agy",
        ..Default::default()
    };
    let Some(text) = read_bounded_tail(&cand.path, cand.size, BOUNDED_TAIL_BYTES) else {
        return res;
    };

    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty()
            || !trimmed.starts_with('{')
            || (!trimmed.contains("input_tokens") && !trimmed.contains("output_tokens"))
        {
            continue;
        }
        let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
            continue;
        };
        let usage = val.get("usage").unwrap_or(&val);
        let input = usage.get("input_tokens").and_then(Value::as_u64).unwrap_or(0);
        let cache_read = usage
            .get("cache_read_tokens")
            .or_else(|| usage.get("cache_read_input_tokens"))
            .and_then(Value::as_u64)
            .unwrap_or(0);
        let cache_create = usage
            .get("cache_creation_input_tokens")
            .and_then(Value::as_u64)
            .unwrap_or(0);
        let output = usage
            .get("output_tokens")
            .and_then(Value::as_u64)
            .unwrap_or(0);
        let total = input + cache_read + cache_create + output;
        if total == 0 {
            continue;
        }

        let raw_model = val.get("model").and_then(Value::as_str).unwrap_or("");
        let model = display_model_name(raw_model);
        let date = val
            .get("created_at")
            .or_else(|| val.get("timestamp"))
            .and_then(Value::as_str)
            .and_then(parse_iso_to_local_date)
            .unwrap_or_else(|| fallback_date.to_string());

        res.had_usage = true;
        *res.daily_tokens.entry(date).or_insert(0) += total;
        *res.model_tokens.entry(model).or_insert(0) += total;
    }
    res
}

fn scan_codex_file(cand: &UsageCandidate, fallback_date: &str) -> FileUsageResult {
    let mut res = FileUsageResult {
        provider: "codex",
        ..Default::default()
    };
    let Some(tail) = read_bounded_tail(&cand.path, cand.size, CODEX_TAIL_BYTES) else {
        return res;
    };

    let mut raw_model = String::new();
    let mut latest_cumulative: Option<(String, u64)> = None;
    let mut incremental_events: Vec<(String, u64)> = Vec::new();

    for line in tail.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty()
            || !trimmed.starts_with('{')
            || (!trimmed.contains("token") && !trimmed.contains("model"))
        {
            continue;
        }
        let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
            continue;
        };
        let rec_type = val.get("type").and_then(Value::as_str).unwrap_or("");
        let payload = val.get("payload").unwrap_or(&val);
        let date = val
            .get("timestamp")
            .and_then(Value::as_str)
            .and_then(parse_iso_to_local_date)
            .unwrap_or_else(|| fallback_date.to_string());

        if rec_type == "turn_context" {
            if let Some(m) = payload.get("model").and_then(Value::as_str)
                && !m.trim().is_empty()
            {
                raw_model = m.trim().to_string();
            }
        } else if rec_type == "event_msg" {
            let ev_type = payload.get("type").and_then(Value::as_str).unwrap_or("");
            if ev_type == "thread_settings_applied"
                && let Some(m) = payload
                    .get("thread_settings")
                    .and_then(|ts| ts.get("model"))
                    .and_then(Value::as_str)
                && !m.trim().is_empty()
            {
                raw_model = m.trim().to_string();
            } else if ev_type == "token_count"
                && let Some(info) = payload.get("info")
            {
                if let Some(total) = info
                    .get("total_token_usage")
                    .and_then(extract_codex_obj_tokens)
                {
                    latest_cumulative = Some((date.clone(), total));
                } else if let Some(last) = info
                    .get("last_token_usage")
                    .and_then(extract_codex_obj_tokens)
                {
                    incremental_events.push((date.clone(), last));
                }
            }
        } else if rec_type == "token_usage_record" {
            if let Some(total) = payload
                .get("thread_token_usage")
                .and_then(extract_codex_obj_tokens)
            {
                latest_cumulative = Some((date.clone(), total));
            } else if let Some(last) = payload.get("usage").and_then(extract_codex_obj_tokens) {
                incremental_events.push((date.clone(), last));
            }
        } else if let Some(usage) = val
            .get("usage")
            .or_else(|| payload.get("usage"))
            .and_then(extract_codex_obj_tokens)
        {
            incremental_events.push((date, usage));
        }
    }

    if raw_model.is_empty() && cand.size > CODEX_TAIL_BYTES {
        let head = read_head_sample(&cand.path, CODEX_HEAD_BYTES);
        for line in head.lines() {
            let trimmed = line.trim();
            if trimmed.is_empty() || !trimmed.starts_with('{') {
                continue;
            }
            let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
                continue;
            };
            let payload = val.get("payload").unwrap_or(&val);
            if let Some(m) = payload
                .get("model")
                .or_else(|| {
                    payload
                        .get("thread_settings")
                        .and_then(|ts| ts.get("model"))
                })
                .and_then(Value::as_str)
                && !m.trim().is_empty()
            {
                raw_model = m.trim().to_string();
            }
        }
    }

    let model = display_model_name(&raw_model);

    if let Some((date, total)) = latest_cumulative {
        if total > 0 {
            res.had_usage = true;
            *res.daily_tokens.entry(date).or_insert(0) += total;
            *res.model_tokens.entry(model).or_insert(0) += total;
        }
    } else {
        for (date, tokens) in incremental_events {
            if tokens > 0 {
                res.had_usage = true;
                *res.daily_tokens.entry(date).or_insert(0) += tokens;
                *res.model_tokens.entry(model.clone()).or_insert(0) += tokens;
            }
        }
    }

    res
}

fn extract_codex_obj_tokens(obj: &Value) -> Option<u64> {
    if let Some(total) = obj.get("total_tokens").and_then(Value::as_u64)
        && total > 0
    {
        return Some(total);
    }
    let input = obj.get("input_tokens").and_then(Value::as_u64).unwrap_or(0);
    let output = obj
        .get("output_tokens")
        .and_then(Value::as_u64)
        .unwrap_or(0);
    let sum = input + output;
    (sum > 0).then_some(sum)
}

fn display_model_name(raw_model: &str) -> String {
    let (norm, _) = normalize_model_display(raw_model, "");
    if !norm.is_empty() {
        return norm;
    }
    let trimmed = raw_model.trim();
    if !trimmed.is_empty() && !trimmed.starts_with("MODEL_PLACEHOLDER") {
        trimmed.to_string()
    } else {
        "Unknown".to_string()
    }
}

fn format_local_date(epoch_secs: i64) -> String {
    let mut tm = MaybeUninit::<libc::tm>::uninit();
    let t = epoch_secs as libc::time_t;
    let ok = unsafe { !libc::localtime_r(&t, tm.as_mut_ptr()).is_null() };
    if ok {
        let tm = unsafe { tm.assume_init() };
        format!(
            "{:04}-{:02}-{:02}",
            tm.tm_year + 1900,
            tm.tm_mon + 1,
            tm.tm_mday
        )
    } else {
        civil_from_days(epoch_secs.div_euclid(86_400))
    }
}

fn last_30_local_days(now_secs: i64) -> Vec<String> {
    let mut days = Vec::with_capacity(30);
    for offset in (0..30).rev() {
        let day_secs = now_secs - (offset as i64) * 86_400;
        let date = format_local_date(day_secs);
        if days.last() != Some(&date) {
            days.push(date);
        }
    }
    days
}

fn parse_iso_to_local_date(ts: &str) -> Option<String> {
    let trimmed = ts.trim();
    let bytes = trimmed.as_bytes();
    if bytes.len() < 10 {
        return None;
    }
    let year: i64 = trimmed.get(0..4)?.parse().ok()?;
    if bytes[4] != b'-' || bytes[7] != b'-' {
        return None;
    }
    let month: i64 = trimmed.get(5..7)?.parse().ok()?;
    let day: i64 = trimmed.get(8..10)?.parse().ok()?;
    if !(1..=12).contains(&month) || !(1..=31).contains(&day) {
        return None;
    }

    if bytes.len() < 19 || (bytes[10] != b'T' && bytes[10] != b' ') {
        return Some(format!("{year:04}-{month:02}-{day:02}"));
    }

    let hour: i64 = trimmed.get(11..13)?.parse().ok()?;
    let min: i64 = trimmed.get(14..16)?.parse().ok()?;
    let sec: i64 = trimmed.get(17..19)?.parse().ok()?;
    let mut epoch = days_from_civil(year, month, day) * 86_400 + hour * 3_600 + min * 60 + sec;

    // Parse optional timezone suffix (`Z` or `+HH:MM` / `-HH:MM`).
    let rest = &trimmed[19..];
    let tz_start = rest.find(|c: char| c == 'Z' || c == 'z' || c == '+' || c == '-');
    if let Some(pos) = tz_start {
        let tz = &rest[pos..];
        if !tz.starts_with('Z') && !tz.starts_with('z') && tz.len() >= 6 {
            let sign: i64 = if tz.starts_with('-') { -1 } else { 1 };
            if let (Ok(tzh), Ok(tzm)) = (tz[1..3].parse::<i64>(), tz[4..6].parse::<i64>()) {
                epoch -= sign * (tzh * 3_600 + tzm * 60);
            }
        }
    }

    Some(format_local_date(epoch))
}

/// Howard Hinnant's civil-to-days algorithm (days since 1970-01-01).
fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = y - if m <= 2 { 1 } else { 0 };
    let era = if y >= 0 { y } else { y - 399 } / 400;
    let yoe = y - era * 400;
    let doy = (153 * (m + if m > 2 { -3 } else { 9 }) + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

fn civil_from_days(z: i64) -> String {
    let z = z + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = mp + if mp < 10 { 3 } else { -9 };
    let year = y + if m <= 2 { 1 } else { 0 };
    format!("{year:04}-{m:02}-{d:02}")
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

    fn temp_roots(tag: &str) -> (PathBuf, UsageRoots) {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let root = env::temp_dir().join(format!(
            "lapisd_usage_test_{}_{}_{}",
            tag,
            process::id(),
            nanos
        ));
        let roots = UsageRoots {
            claude_projects_dir: root.join("claude"),
            codex_sessions_dir: root.join("codex"),
            agy_brain_dir: root.join("agy"),
        };
        fs::create_dir_all(&roots.claude_projects_dir).unwrap();
        fs::create_dir_all(&roots.codex_sessions_dir).unwrap();
        fs::create_dir_all(&roots.agy_brain_dir).unwrap();
        (root, roots)
    }

    #[test]
    fn aggregates_30_day_usage_and_deduplicates_claude_blocks() {
        let (root, roots) = temp_roots("agg");
        let (now_secs, now_ms) = current_epoch_secs_and_ms();
        let today = format_local_date(now_secs);
        let yesterday = format_local_date(now_secs - 86_400);

        // Claude: two blocks with same message.id should only count once (1000 + 200 + 50 = 1250).
        let claude_proj = roots.claude_projects_dir.join("-tmp-p");
        fs::create_dir_all(&claude_proj).unwrap();
        fs::write(
            claude_proj.join("s1.jsonl"),
            format!(
                concat!(
                    r#"{{"type":"assistant","timestamp":"{}T12:00:00","message":{{"id":"m1","model":"claude-opus-5-5","usage":{{"input_tokens":1000,"cache_read_input_tokens":200,"output_tokens":50}}}}}}"#,
                    "\n",
                    r#"{{"type":"assistant","timestamp":"{}T12:00:01","message":{{"id":"m1","model":"claude-opus-5-5","usage":{{"input_tokens":1000,"cache_read_input_tokens":200,"output_tokens":50}}}}}}"#,
                    "\n"
                ),
                today, today
            ),
        )
        .unwrap();

        // Codex: cumulative total_token_usage = 5000 on yesterday.
        let codex_day = roots.codex_sessions_dir.join("2026").join("12");
        fs::create_dir_all(&codex_day).unwrap();
        fs::write(
            codex_day.join("rollout-test.jsonl"),
            format!(
                concat!(
                    r#"{{"type":"turn_context","payload":{{"model":"gpt-6.2-astra"}}}}"#,
                    "\n",
                    r#"{{"type":"event_msg","timestamp":"{}T12:00:00","payload":{{"type":"token_count","info":{{"total_token_usage":{{"total_tokens":5000}}}}}}}}"#,
                    "\n"
                ),
                yesterday
            ),
        )
        .unwrap();

        // Agy: 300 tokens today.
        let agy_logs = roots
            .agy_brain_dir
            .join("b1")
            .join(".system_generated")
            .join("logs");
        fs::create_dir_all(&agy_logs).unwrap();
        fs::write(
            agy_logs.join("transcript.jsonl"),
            format!(
                r#"{{"type":"PLANNER_RESPONSE","created_at":"{}T12:00:00","model":"gemini-4-neon-xhigh","input_tokens":250,"output_tokens":50}}"#,
                today
            ),
        )
        .unwrap();

        let summary = compute_usage_summary_in_roots(&roots, now_secs, now_ms);
        assert_eq!(summary.daily.len(), 30);
        assert_eq!(summary.today_tokens, 1550);
        assert_eq!(summary.month_tokens, 6550);
        assert_eq!(summary.providers.len(), 3);
        assert_eq!(summary.providers[0].provider, "codex");
        assert_eq!(summary.providers[0].month_tokens, 5000);
        assert_eq!(summary.providers[0].top_models[0].model, "Astra");

        let claude = summary.providers.iter().find(|p| p.provider == "claude").unwrap();
        assert_eq!(claude.today_tokens, 1250);
        assert_eq!(claude.sessions_count, 1);

        let _ = fs::remove_dir_all(&root);
    }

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
    fn public_usage_and_chime_helpers_run_cleanly() {
        let summary = compute_usage_summary();
        assert_eq!(summary.daily.len(), 30);
        assert_eq!(sanitize_kind("Needs!!"), "needs");
        assert_eq!(sanitize_kind("   "), "needs");
        // Keep function reference live without playing audio during unit test.
        let _fn_ptr: fn(&str) = play_chime_kind;
    }
}
