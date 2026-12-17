// Local cache only. OneDrive I/O is performed by skkeleton_sync.py.
const root = new URL("../../../", import.meta.url);
const cache = new URL("incoming.json", root);
const journal = new URL("deletions.log", root);
const encoder = new TextEncoder();
const decoder = new TextDecoder();
const hex = (s: string) =>
  Array.from(encoder.encode(s), (b) => b.toString(16).padStart(2, "0")).join(
    "",
  );
const decode = (s: string) =>
  decoder.decode(Uint8Array.from(s.match(/../g) ?? [], (x) => parseInt(x, 16)));
// Decode only literal SKK escapes. Never evaluate dictionary expressions.
export function literal(token: string) {
  const value = token.split(";")[0];
  const match = /^\(concat "(.*)"\)$/.exec(value);
  if (!match) return value;
  return match[1].replace(
    /\\([0-3][0-7]{2}|["\\])/g,
    (_, part) =>
      part.length === 1 ? part : String.fromCharCode(parseInt(part, 8)),
  );
}
const identity = (word: string, candidate: string) =>
  word + "\0" + literal(candidate);
const section = (mode: string) => mode === "okuriari" ? 0 : 1;
let words: Map<string, string[]>[] = [new Map(), new Map()];
let blocked = new Map<string, Set<string>>();
let stamp = "";

function version(path: URL) {
  try {
    const info = Deno.statSync(path);
    return [info.ino, info.mtime?.getTime(), info.size].join(":");
  } catch (error) {
    if (!(error instanceof Deno.errors.NotFound)) throw error;
    return "-";
  }
}

function refresh() {
  const current = version(cache) + "/" + version(journal);
  if (stamp === current) return;
  const data = JSON.parse(Deno.readTextFileSync(cache));
  words = data.words.map((entries: Record<string, string[]>) =>
    new Map(Object.entries(entries))
  );
  blocked = new Map();
  for (const [key, candidate, ids] of data.blocked) {
    blocked.set(identity(key, candidate), new Set(ids));
  }
  // Replay local actions since the last exchange, including actions by other editors.
  const seen = new Set(data.seen);
  const cleared = new Map<string, Set<string>>();
  if (version(journal) !== "-") {
    for (const line of Deno.readTextFileSync(journal).split("\n")) {
      if (!line.endsWith("\tEND")) continue;
      const [op, id, k, c, , ids] = line.split("\t");
      if (seen.has(id)) continue;
      const pair = decode(k) + "\0" + decode(c);
      if (op === "D") {
        if (!blocked.has(pair)) blocked.set(pair, new Set());
        blocked.get(pair)!.add(id);
      } else if (op === "R") {
        if (!cleared.has(pair)) cleared.set(pair, new Set());
        for (const target of ids.split(",")) cleared.get(pair)!.add(target);
      }
    }
  }
  for (const [pair, ids] of cleared) {
    for (const id of ids) blocked.get(pair)?.delete(id);
  }
  stamp = current;
}

function record(
  mode: string,
  word: string,
  candidate: string,
  clears?: string[],
) {
  const text = literal(candidate);
  if (
    !word || !text || /\s/.test(word) ||
    Array.from(word + text).some((c) => c.charCodeAt(0) < 32)
  ) return;
  const row = [
    clears ? "R" : "D",
    crypto.randomUUID(),
    hex(word),
    hex(text),
    section(mode),
  ];
  if (clears) row.push(clears.join(","));
  Deno.writeTextFileSync(journal, row.join("\t") + "\tEND\n", {
    append: true,
    mode: 0o600,
  });
  stamp = "";
}

export function purge(mode: string, word: string, candidate: string) {
  record(mode, word, candidate);
}

// Capture only the deletions already observed when the registration prompt opens.
// Reordering a candidate through ordinary conversion must never restore it.
export function registration(mode: string, word: string) {
  refresh();
  const observed = blocked;
  return (candidate: string) => {
    const ids = observed.get(identity(word, candidate));
    if (ids?.size) record(mode, word, candidate, [...ids]);
  };
}

export function lookup(mode: string, word: string, local: string[]) {
  refresh();
  const merged = new Set([...local, ...(words[section(mode)].get(word) ?? [])]);
  return [...merged].filter((c) => !blocked.get(identity(word, c))?.size);
}

export function complete(
  results: Map<string, Set<string>>,
  prefix: string,
  feed: string,
) {
  refresh();
  for (const [key, candidates] of words[1]) {
    if (
      !results.has(key) &&
      (feed || !key.startsWith(prefix) ||
        (prefix.length === 1 && key !== prefix))
    ) continue;
    if (!results.has(key)) results.set(key, new Set());
    for (const c of candidates) results.get(key)!.add(c);
  }
  for (const [key, candidates] of results) {
    for (const c of candidates) {
      if (blocked.get(identity(key, c))?.size) candidates.delete(c);
    }
    if (!candidates.size) results.delete(key);
  }
}
