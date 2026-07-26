//! Simple prefix Trie used for sub-millisecond rule-based candidate lookup.

use std::collections::HashMap;

#[derive(Debug, Default)]
pub struct TrieNode {
    children: HashMap<char, TrieNode>,
    terminal: bool,
    /// Sum of frequencies of all entries that end at this node.
    weight: u32,
}

#[derive(Debug, Default)]
pub struct Trie {
    root: TrieNode,
}

impl Trie {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn insert(&mut self, word: &str) {
        let mut node = &mut self.root;
        for ch in word.chars() {
            node = node.children.entry(ch).or_default();
            node.weight += 1;
        }
        node.terminal = true;
        node.weight = node.weight.max(1);
    }

    /// Remove a word from the trie (unmark its terminal node and prune
    /// now-unused branches). No-op if the word was never inserted.
    pub fn remove(&mut self, word: &str) {
        let chars: Vec<char> = word.chars().collect();
        Self::remove_rec(&mut self.root, &chars, 0);
    }

    /// Returns true if the child node at this level became prunable.
    fn remove_rec(node: &mut TrieNode, chars: &[char], depth: usize) -> bool {
        if depth == chars.len() {
            node.terminal = false;
            return node.children.is_empty();
        }
        let ch = chars[depth];
        let prune_child = match node.children.get_mut(&ch) {
            Some(child) => Self::remove_rec(child, chars, depth + 1),
            None => return false,
        };
        if prune_child {
            node.children.remove(&ch);
        }
        !node.terminal && node.children.is_empty()
    }

    /// Collect up to `limit` entries that share the given prefix, in insertion order.
    pub fn prefix_matches(&self, prefix: &str, limit: usize) -> Vec<String> {
        let mut node = &self.root;
        for ch in prefix.chars() {
            match node.children.get(&ch) {
                Some(next) => node = next,
                None => return Vec::new(),
            }
        }
        let mut results = Vec::new();
        Self::collect(node, &mut String::from(prefix), &mut results, limit);
        results
    }

    fn collect(node: &TrieNode, prefix: &mut String, out: &mut Vec<String>, limit: usize) {
        if out.len() >= limit {
            return;
        }
        if node.terminal {
            out.push(prefix.clone());
        }
        // Stable, deterministic ordering.
        let mut keys: Vec<char> = node.children.keys().copied().collect();
        keys.sort();
        for ch in keys {
            if out.len() >= limit {
                break;
            }
            prefix.push(ch);
            if let Some(child) = node.children.get(&ch) {
                Self::collect(child, prefix, out, limit);
            }
            prefix.pop();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn prefix_lookup() {
        let mut t = Trie::new();
        t.insert("hello");
        t.insert("help");
        t.insert("world");
        let hits = t.prefix_matches("hel", 10);
        assert_eq!(hits, vec!["hello", "help"]);
    }

    #[test]
    fn remove_word() {
        let mut t = Trie::new();
        t.insert("hello");
        t.insert("help");
        t.remove("hello");
        assert_eq!(t.prefix_matches("hel", 10), vec!["help"]);
        // Removing a shorter prefix word keeps longer words intact.
        t.insert("he");
        t.remove("he");
        assert_eq!(t.prefix_matches("he", 10), vec!["help"]);
        // Removing a non-existent word is a no-op.
        t.remove("nothere");
        assert_eq!(t.prefix_matches("he", 10), vec!["help"]);
    }
}
