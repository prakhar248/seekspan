# ADR 0006 — Literal local filename search

**Status** — Accepted for the local repository API and schema v3.

## Query contract

`LocalSearchRepository.search` trims the query with Dart `String.trim()`. Internal whitespace, quotes, apostrophes, punctuation, percent, underscores, operators and emoji are literal. An empty trimmed query returns an empty page, including when a filter is present. Text and filters each accept up to 512 UTF-16 code units before trimming. NUL, malformed UTF-16 and excessive lengths raise a path-free `DatabaseError.invalidInput`.

Filename comparison maps ASCII A–Z to a–z and preserves every other scalar. For example, `É.txt` matches `É.TXT`, while `é`, a decomposed acute accent, and `ss` versus `ß` retain their distinct spellings. One- and two-scalar queries use the same rules. This choice makes the key reproducible inside SQLite for existing rows and for every writer. Dart's Unicode lowercasing, full case folding and canonical normalization are different operations. Adopting richer filename semantics requires a versioned key and index rebuild. Original names remain available for display. [SQLite lower](https://www.sqlite.org/lang_corefunc.html#lower)

The optional extension filter uses the indexed extension field. It follows the existing writer convention of trimming, applying Dart lowercase and removing one leading dot. An empty suffix selects extensionless files. Further dots in a filter are invalid. Scanners take the suffix after the final dot, with an empty extension for `.hidden`, `trailing.` and names without a dot. Root IDs match exactly.

## Retrieval and ordering

Migration 3 adds `files.folded`, a virtual generated column using SQLite's built-in `lower(name)`, and a B-tree on `(folded, id, root_id, extension)`. Creating the index computes keys for existing published rows inside the migration transaction. SQLite maintains it on inserts, updates, deletes, cascades and rollback, including direct repository writes. Roots, text file IDs, locators, staging and run history keep their existing representation. There is no application-managed dual write. An integrity diagnostic can run `PRAGMA integrity_check` on the owner. For damage confined to this index, `REINDEX files_by_search_name` on the exclusive worker rebuilds it from published names. Report broader corruption for separate recovery. [SQLite generated columns](https://www.sqlite.org/gencol.html)

One parameterized statement reads one snapshot. A BINARY range seeks the exact key and all names beginning with it. Its exclusive upper endpoint increments the last incrementable Unicode scalar, carries past trailing U+10FFFF and skips surrogate code points. The exact key sorts before every longer name with that prefix. The second branch checks `instr(folded, term) > 1` for the remaining page slots. The result is exact, then prefix, then substring, with folded UTF-8 filename and binary stable ID as tie breakers. Duplicate names in separate roots retain distinct identities. Unknown modification times stay null and have no effect on ordering. Stem bonuses and numerical scoring would add no information needed for these three tiers.

The substring branch can scan the entire filename index for rare or missing terms. Both filters apply before either branch limit. The index carries filter values and avoids a second extension-first index on every write. Metadata and stored root status are fetched for the bounded page. SQLite can run the same predicates as a table scan without the auxiliary B-tree. No wildcard escaping or expression parsing is required.

## FTS5 evaluation

The worker retains its general FTS5 probe. Production search uses the ordinary schema on all platforms, including builds without FTS5 or trigram. The benchmark separately creates a real case-sensitive trigram virtual table, indexes the folded keys and executes phrase matches with doubled quotation marks and an `instr` verification. Short terms use literal retrieval. The temporary prototype can use SQLite rowids because its fixture is static while queried. The persistent `files.id` is a text primary key, and the table's implicit integer rowid is unsuitable as a permanent public identifier.

Trigrams improved selective misses and rare terms in the Windows measurements. Common substrings returned many candidates for ranking, and the ordered B-tree met the 100,000-file target across the measured workload. An ordinary FTS table would duplicate text. External-content and contentless designs would still need postings, durable row mapping, synchronization and a capability transition policy. The B-tree keeps the current transaction and recovery model. Revisit the tradeoff for larger catalogs or a measured workload dominated by rare substrings. [Measured comparison](../TESTING.md#local-filename-search) · [SQLite trigram tokenizer](https://www.sqlite.org/fts5.html#the_trigram_tokenizer)

## Continuations, concurrency and privacy

Pages default to 50, accept 1–200, and fetch one lookahead row. The cursor binds the normalized query and filters to the last match tier, folded filename and stable ID. No total hit count is computed. A cursor is stable across pages on an unchanged index. Each subsequent request reads a fresh snapshot. A concurrent publication, mutation or root removal can move or remove a result. Restart at page one after a known change. There is no multi-page snapshot or revision marker.

Callers may pass a monotonically increasing request ID and discard a reply that does not match the latest input. The shared worker executes one request at a time, rejects overflow at 64 pending requests with `busy`, and reports closure and worker loss through existing structured errors. Active SQL runs to completion. A search submitted behind publication waits for its commit or rollback.

Local results contain the opaque file and root IDs, original filename, extension, size, UTC modification time, match kind and recorded root status. Every result represents published metadata, even when its recorded status is `indexed`. A failed refresh or revoked SAF grant can leave the previous successful observation visible. Removing its registration removes those results. Search performs no filesystem access and logs no term, name or locator. Peer disclosure needs a separate grant-filtered contract. Future retrieval must resolve the ID and validate the current grant, root containment and opened object.
