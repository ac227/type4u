# Bundled data

## `pinyin-index.json`

Character → pinyin reverse index. Originally generated from the previous Rust
engine (the `pinyin` crate). The character order inside each syllable bucket was
re-sorted by character weights from Rime's `pinyin_simp` dictionary.

## `pinyin-words.json`

Pinyin → word index (`shenme` → `什么`). Word entries from Rime's `pinyin_simp`
dictionary are merged with the jieba dictionary (`dict.txt`); pinyin for jieba
words was produced at build time with pypinyin (not bundled). Entries are
ranked by a blend of Rime weights and jieba frequencies, top 8 per key, 2–6
Han characters.

## `pinyin-abbrev.json`

Initial-letter shorthand (`nh` → `你好`, `bj` → `北京`), derived from the same
merged word list: the first letter of each syllable, top 6 per key.

## `english-words.json`

~20k English words and counts used for mixed Chinese/English suggestions.
Common-word counts come from the Google Web Trillion Word Corpus, as
distributed by Peter Norvig (`count_1w.txt`) and the cleaned 20k list from
`first20hours/google-10000-english`; a small curated list of developer and
brand terms was added. That corpus is distributed by the Linguistic Data
Consortium; its license permits educational and personal/research use. For
commercial distribution, license the corpus from the LDC or replace this file.

## jieba

The jieba dictionary is MIT licensed:
https://github.com/fxsjy/jieba

## Source

Rime `pinyin_simp` dictionary, https://github.com/rime/rime-pinyin-simp
(`pinyin_simp.dict.yaml`, Apache License 2.0). The dictionary is itself derived
from the Android open source PinyinIME project.

Licensed under the Apache License, Version 2.0:
http://www.apache.org/licenses/LICENSE-2.0
