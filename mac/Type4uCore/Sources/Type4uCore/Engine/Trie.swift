import Foundation

/// Simple prefix trie used for sub-millisecond rule-based candidate lookup.
public final class Trie {
    private final class Node {
        var children: [Character: Node] = [:]
        var terminal = false
        /// Sum of insertions passing through this node.
        var weight: UInt32 = 0
    }

    private let root = Node()

    public init() {}

    public func insert(_ word: String) {
        var node = root
        for ch in word {
            if let next = node.children[ch] {
                node = next
            } else {
                let next = Node()
                node.children[ch] = next
                node = next
            }
            node.weight &+= 1
        }
        node.terminal = true
        node.weight = max(node.weight, 1)
    }

    /// Remove a word, pruning branches that are no longer used.
    public func remove(_ word: String) {
        let chars = Array(word)
        _ = removeRec(node: root, chars: chars, depth: 0)
    }

    /// Returns true when the child node at this level became prunable.
    @discardableResult
    private func removeRec(node: Node, chars: [Character], depth: Int) -> Bool {
        if depth == chars.count {
            node.terminal = false
            return node.children.isEmpty
        }
        let ch = chars[depth]
        guard let child = node.children[ch] else { return false }
        let prunable = removeRec(node: child, chars: chars, depth: depth + 1)
        if prunable {
            node.children.removeValue(forKey: ch)
        }
        return !node.terminal && node.children.isEmpty
    }

    /// Collect up to `limit` entries sharing the given prefix, deterministically.
    public func prefixMatches(_ prefix: String, limit: Int) -> [String] {
        var node = root
        for ch in prefix {
            guard let next = node.children[ch] else { return [] }
            node = next
        }
        var results: [String] = []
        var buffer = prefix
        collect(node: node, prefix: &buffer, out: &results, limit: limit)
        return results
    }

    private func collect(node: Node, prefix: inout String, out: inout [String], limit: Int) {
        if out.count >= limit { return }
        if node.terminal {
            out.append(prefix)
        }
        for ch in node.children.keys.sorted() {
            if out.count >= limit { break }
            prefix.append(ch)
            if let child = node.children[ch] {
                collect(node: child, prefix: &prefix, out: &out, limit: limit)
            }
            prefix.removeLast()
        }
    }
}
