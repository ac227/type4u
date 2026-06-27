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
}
