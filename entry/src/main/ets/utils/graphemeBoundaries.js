// Ark's Intl.Segmenter is not declared in the current ArkTS SDK typings.
const segmenter = new Intl.Segmenter('zh', { granularity: 'grapheme' });

export function graphemeBoundaries(text) {
  const ends = [];
  for (const part of segmenter.segment(text)) ends.push(part.index + part.segment.length);
  return ends;
}

// Emoji modifiers, flags and ZWJ sequences can arrive in separate native writes.
export function pendingEmoji(cluster) {
  return /[\p{Extended_Pictographic}\p{Regional_Indicator}\u200d]/u.test(cluster);
}
