enum FilenameMatch { exact, prefix, substring, imageText }

final unsafeSnippet = RegExp(
  r'[\x00-\x1f\x7f-\x9f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]',
);

bool imageQuery(String term) =>
    term.length <= 120 &&
    term.runes.length >= 3 &&
    !unsafeSnippet.hasMatch(term);

String foldName(String value) =>
    value.replaceAllMapped(RegExp('[A-Z]'), (match) => match[0]!.toLowerCase());

String? normalizeExtension(String? value) {
  final suffix = value?.trim().toLowerCase();
  return suffix != null && suffix.startsWith('.')
      ? suffix.substring(1)
      : suffix;
}

/// SQLite BINARY on UTF-8 compares scalar values, unlike String.compareTo.
int compareFolded(String a, String b) {
  final left = a.runes.iterator, right = b.runes.iterator;
  while (left.moveNext()) {
    if (!right.moveNext()) return 1;
    final order = left.current.compareTo(right.current);
    if (order != 0) return order;
  }
  return right.moveNext() ? -1 : 0;
}

String finalExtension(String name) {
  final dot = name.lastIndexOf('.');
  return dot <= 0 || dot == name.length - 1
      ? ''
      : name.substring(dot + 1).toLowerCase();
}
