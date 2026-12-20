use std::collections::{HashMap, HashSet};

pub const LIGATURE_MARK_CHARACTER: char = '\\';
pub const MAX_LIGATURE_TRIGGER_UTF16_LEN: usize = 16;
pub const DEFAULT_EXPORT_TEMPLATE: &str = "%FILE% 翻译：XXX";

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct LigatureRule {
    pub trigger: String,
    pub replacement: String,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct LigatureMatch {
    pub utf16_location: u32,
    pub utf16_length: u32,
    pub replacement: String,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct LigatureShadowWarning {
    pub shadowed_trigger: String,
    pub shadowing_trigger: String,
}

/// Matches a `\<trigger>` sequence immediately preceding `caret_utf16_location` in `text`.
/// Returns the UTF-16 range covering `\<trigger>` and its replacement string.
#[uniffi::export]
pub fn match_ligature_replacement(
    text: String,
    caret_utf16_location: u32,
    rules: Vec<LigatureRule>,
) -> Option<LigatureMatch> {
    let utf16: Vec<u16> = text.encode_utf16().collect();
    let caret = caret_utf16_location as usize;
    if caret < 2 || caret > utf16.len() {
        return None;
    }

    // Deduplicate triggers keeping the last configured rule, then check longest triggers first.
    let mut deduped: HashMap<String, String> = HashMap::new();
    for rule in rules {
        let trigger_utf16_len = rule.trigger.encode_utf16().count();
        if rule.trigger.is_empty() || trigger_utf16_len > MAX_LIGATURE_TRIGGER_UTF16_LEN {
            continue;
        }
        deduped.insert(rule.trigger, rule.replacement);
    }
    if deduped.is_empty() {
        return None;
    }

    let mut sorted_rules: Vec<(String, String, Vec<u16>)> = deduped
        .into_iter()
        .map(|(trigger, replacement)| {
            let mut pattern_utf16 = Vec::with_capacity(1 + trigger.len());
            pattern_utf16.push(LIGATURE_MARK_CHARACTER as u16);
            pattern_utf16.extend(trigger.encode_utf16());
            (trigger, replacement, pattern_utf16)
        })
        .collect();
    sorted_rules.sort_by(|a, b| b.2.len().cmp(&a.2.len()).then_with(|| a.0.cmp(&b.0)));

    for (_, replacement, pattern_utf16) in sorted_rules {
        let pattern_len = pattern_utf16.len();
        if caret >= pattern_len && utf16[caret - pattern_len..caret] == pattern_utf16[..] {
            return Some(LigatureMatch {
                utf16_location: (caret - pattern_len) as u32,
                utf16_length: pattern_len as u32,
                replacement,
            });
        }
    }
    None
}

/// Detects rules whose trigger cannot be typed sequentially because a shorter active
/// trigger is a strict prefix of it (e.g. `\c` fires immediately and shadows `\cc`).
#[uniffi::export]
pub fn detect_ligature_prefix_shadowing(rules: Vec<LigatureRule>) -> Vec<LigatureShadowWarning> {
    let mut active_triggers: Vec<String> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();
    for rule in rules {
        if rule.trigger.is_empty()
            || rule.trigger.encode_utf16().count() > MAX_LIGATURE_TRIGGER_UTF16_LEN
        {
            continue;
        }
        if seen.insert(rule.trigger.clone()) {
            active_triggers.push(rule.trigger);
        }
    }

    let mut warnings = Vec::new();
    for longer in &active_triggers {
        let longer_chars = longer.chars().count();
        let mut prefixes: Vec<&String> = active_triggers
            .iter()
            .filter(|shorter| shorter.chars().count() < longer_chars && longer.starts_with(shorter.as_str()))
            .collect();
        prefixes.sort_by_key(|s| s.chars().count());
        if let Some(shorter) = prefixes.first() {
            warnings.push(LigatureShadowWarning {
                shadowed_trigger: longer.clone(),
                shadowing_trigger: (*shorter).clone(),
            });
        }
    }
    warnings
}

/// Detects triggers that appear more than once across active rules (earlier entries are
/// silently overridden by the last entry during matching).
#[uniffi::export]
pub fn detect_ligature_duplicate_triggers(rules: Vec<LigatureRule>) -> Vec<String> {
    let mut counts: HashMap<String, usize> = HashMap::new();
    for rule in rules {
        if rule.trigger.is_empty()
            || rule.trigger.encode_utf16().count() > MAX_LIGATURE_TRIGGER_UTF16_LEN
        {
            continue;
        }
        *counts.entry(rule.trigger).or_insert(0) += 1;
    }
    let mut duplicates: Vec<String> = counts
        .into_iter()
        .filter_map(|(trigger, count)| (count > 1).then_some(trigger))
        .collect();
    duplicates.sort();
    duplicates
}

fn is_illegal_filename_char(ch: char) -> bool {
    matches!(ch, ':' | '*' | '?' | '<' | '>' | '|' | '/' | '"' | '\\' | '\n' | '\r')
}

#[uniffi::export]
pub fn sanitize_export_template(raw: String) -> String {
    raw.chars()
        .filter(|&ch| !is_illegal_filename_char(ch))
        .collect()
}

fn extract_file_base(file_name: &str) -> String {
    let suffix = ".proofread.json";
    if file_name.len() > suffix.len() {
        let offset = file_name.len() - suffix.len();
        if let Some(tail) = file_name.get(offset..)
            && tail.eq_ignore_ascii_case(suffix)
        {
            return file_name[..offset].to_string();
        }
    }
    match file_name.rfind('.') {
        Some(dot) if dot > 0 => file_name[..dot].to_string(),
        _ => file_name.to_string(),
    }
}

#[uniffi::export]
pub fn resolve_export_base_name(
    use_template: bool,
    template: String,
    current_file_name: Option<String>,
    current_dir_name: Option<String>,
    images_dir_name: Option<String>,
) -> String {
    let file_base = current_file_name
        .filter(|s| !s.is_empty())
        .map(|s| extract_file_base(&s))
        .unwrap_or_else(|| "translation".to_string());

    let dir_name = current_dir_name
        .as_deref()
        .filter(|s| !s.is_empty())
        .or_else(|| images_dir_name.as_deref().filter(|s| !s.is_empty()))
        .unwrap_or("Project");
    let project_name = images_dir_name
        .as_deref()
        .filter(|s| !s.is_empty())
        .or_else(|| current_dir_name.as_deref().filter(|s| !s.is_empty()))
        .unwrap_or("Project");

    if !use_template {
        return file_base;
    }

    let cleaned = sanitize_export_template(template);
    let cleaned_trimmed = cleaned.trim();
    if cleaned_trimmed.is_empty() {
        return file_base;
    }

    let expanded = cleaned_trimmed
        .replace("%FILE%", &file_base)
        .replace("%DIR%", dir_name)
        .replace("%PROJECT%", project_name);
    let final_sanitized = sanitize_export_template(expanded);
    let final_trimmed = final_sanitized.trim();
    if final_trimmed.is_empty() {
        file_base
    } else {
        final_trimmed.to_string()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rule(trigger: &str, replacement: &str) -> LigatureRule {
        LigatureRule {
            trigger: trigger.into(),
            replacement: replacement.into(),
        }
    }

    #[test]
    fn matches_ligature_with_utf16_surrogate_pairs_and_last_rule_wins() {
        // "😀" occupies 2 UTF-16 code units, so "😀\\star" has length 2 + 5 = 7 UTF-16 units.
        let rules = vec![rule("star", "★"), rule("star", "⭐"), rule("s", "§")];
        let matched = match_ligature_replacement("😀\\star".into(), 7, rules).unwrap();
        assert_eq!(matched.utf16_location, 2);
        assert_eq!(matched.utf16_length, 5);
        assert_eq!(matched.replacement, "⭐");
    }

    #[test]
    fn detects_prefix_shadowing_and_duplicates() {
        let rules = vec![
            rule("c", "①"),
            rule("cc", "◎"),
            rule("ccc", "◉"),
            rule("cc", "○"),
        ];
        let warnings = detect_ligature_prefix_shadowing(rules.clone());
        assert_eq!(
            warnings,
            vec![
                LigatureShadowWarning {
                    shadowed_trigger: "cc".into(),
                    shadowing_trigger: "c".into(),
                },
                LigatureShadowWarning {
                    shadowed_trigger: "ccc".into(),
                    shadowing_trigger: "c".into(),
                },
            ]
        );
        assert_eq!(detect_ligature_duplicate_triggers(rules), vec!["cc".to_string()]);
    }

    #[test]
    fn resolves_export_template_and_strips_proofread_suffix() {
        let resolved = resolve_export_base_name(
            true,
            "%PROJECT%_%FILE%_校对:final*".into(),
            Some("ch01.proofread.json".into()),
            Some("work".into()),
            Some("MangaVol1".into()),
        );
        assert_eq!(resolved, "MangaVol1_ch01_校对final");

        let plain = resolve_export_base_name(
            false,
            DEFAULT_EXPORT_TEMPLATE.into(),
            Some("第01话.PROOFREAD.JSON".into()),
            None,
            None,
        );
        assert_eq!(plain, "第01话");

        let fallback = resolve_export_base_name(true, "***".into(), None, None, None);
        assert_eq!(fallback, "translation");
    }
}
