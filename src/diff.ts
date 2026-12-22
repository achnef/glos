// Word-level diff for the compare view: what Glosay removed from what you said,
// and what it added (punctuation, corrections) in the inserted text.

export type Part = { text: string; kind: "same" | "removed" | "added" };

const norm = (w: string) => w.toLowerCase().replace(/[.,!?;:…„”"'()\-–—]/g, "");

export function diffWords(raw: string, cleaned: string): { left: Part[]; right: Part[] } {
  const a = raw.split(/\s+/).filter(Boolean);
  const b = cleaned.split(/\s+/).filter(Boolean);
  const n = a.length, m = b.length;
  // LCS table on normalised words.
  const dp: number[][] = Array.from({ length: n + 1 }, () => new Array(m + 1).fill(0));
  for (let i = n - 1; i >= 0; i--) {
    for (let j = m - 1; j >= 0; j--) {
      dp[i][j] = norm(a[i]) === norm(b[j]) ? dp[i + 1][j + 1] + 1 : Math.max(dp[i + 1][j], dp[i][j + 1]);
    }
  }
  const left: Part[] = [], right: Part[] = [];
  let i = 0, j = 0;
  while (i < n && j < m) {
    if (norm(a[i]) === norm(b[j])) {
      left.push({ text: a[i], kind: "same" });
      // Same word but changed punctuation or capitals counts as an edit on the right.
      right.push({ text: b[j], kind: a[i] === b[j] ? "same" : "added" });
      i++; j++;
    } else if (dp[i + 1][j] >= dp[i][j + 1]) {
      left.push({ text: a[i++], kind: "removed" });
    } else {
      right.push({ text: b[j++], kind: "added" });
    }
  }
  while (i < n) left.push({ text: a[i++], kind: "removed" });
  while (j < m) right.push({ text: b[j++], kind: "added" });
  return { left, right };
}
