//! Frequency table with Levenshtein-distance based "Did you mean?" suggestions.

use std::collections::HashMap;

pub struct FrequencyTable {
    entries: HashMap<String, FrequencyEntry>,
}

#[derive(Debug, Clone)]
pub struct FrequencyEntry {
    pub frequency: u32,
    pub language: String,
}

impl Default for FrequencyTable {
    fn default() -> Self {
        Self::new()
    }
}

impl FrequencyTable {
    pub fn new() -> Self {
        Self {
            entries: HashMap::new(),
        }
    }

    pub fn increment(&mut self, content: &str, language: String, frequency: u32) {
        let entry = self.entries.entry(content.to_string()).or_insert(FrequencyEntry {
            frequency: 0,
            language: language.clone(),
        });
        entry.frequency = entry.frequency.saturating_add(frequency.max(1));
    }

    pub fn get(&self, content: &str) -> Option<&FrequencyEntry> {
        self.entries.get(content)
    }

    pub fn remove(&mut self, content: &str) {
        self.entries.remove(content);
    }

    pub fn levenshtein(a: &str, b: &str) -> usize {
        let a: Vec<char> = a.chars().collect();
        let b: Vec<char> = b.chars().collect();
        if a.is_empty() {
            return b.len();
        }
        if b.is_empty() {
            return a.len();
        }
        let mut prev: Vec<usize> = (0..=b.len()).collect();
        let mut curr = vec![0; b.len() + 1];
        for i in 1..=a.len() {
            curr[0] = i;
            for j in 1..=b.len() {
                let cost = if a[i - 1] == b[j - 1] { 0 } else { 1 };
                curr[j] = (prev[j] + 1)
                    .min(curr[j - 1] + 1)
                    .min(prev[j - 1] + cost);
            }
            std::mem::swap(&mut prev, &mut curr);
        }
        prev[b.len()]
    }

    /// Return up to `limit` entries whose Levenshtein distance to `query` is minimal
    /// (but at most `max_distance`).
    pub fn fuzzy_matches(&self, query: &str, max_distance: usize, limit: usize) -> Vec<(String, usize)> {
        let mut scored: Vec<(String, usize)> = self
            .entries
            .keys()
            .map(|k| (k.clone(), Self::levenshtein(k, query)))
            .filter(|(_, d)| *d <= max_distance)
            .collect();
        scored.sort_by_key(|(text, d)| (*d, text.clone()));
        scored.truncate(limit);
        scored
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn levenshtein_basic() {
        assert_eq!(FrequencyTable::levenshtein("kitten", "sitting"), 3);
        assert_eq!(FrequencyTable::levenshtein("", "abc"), 3);
    }

    #[test]
    fn fuzzy_match() {
        let mut ft = FrequencyTable::new();
        ft.increment("hello", "en".into(), 1);
        ft.increment("help", "en".into(), 1);
        let hits = ft.fuzzy_matches("helo", 1, 5);
        assert!(hits.iter().any(|(w, _)| w == "hello"));
    }
}
