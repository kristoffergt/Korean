// Welcome Korea's menu reader, bundle 3.e315ba0e2ef9. Copied as it is from welcomekorea.org's
// lib/dishes/menuCore.ts by scripts/export-menu-bundle.mjs: do not edit here, take a new bundle instead.
/* THE MENU READER ITSELF, ONE FILE THAT IMPORTS NOTHING (item 68, 15 Dec: his
   "kristoffergt.com keeps its own copy ... and we just parallel update them").
   Everything that turns a Korean menu line into words in another language is
   here, and only the dictionary it reads is passed in:

     - the app's photographed menus (lib/dishes/menuMatch.ts, through
       lib/dishes/menuGloss.ts, which builds a reader over the app's ten
       languages);
     - the server's text menus, the place sheet's Kakao lines and
       kristoffergt.com's leftovers (lib/dishes/menuServer.ts: twelve
       languages, with the words the daily AI reader added on top);
     - kristoffergt.com's own copy: scripts/export-menu-bundle.mjs copies this
       file as it is into the bundle, beside the dictionary as plain JSON, and
       its Deno edge function imports it. So nothing in here may import
       anything, and it must run in a browser, in Node and in Deno.

   How a line is read (unchanged from when this lived in menuGloss.ts and
   menuMatch.ts): it is cut into the longest words the dictionary knows, each
   allowed the misread strokes text recognition makes (a photo's 순실 is
   순살), and a short run nothing knows between known words is a name, spelled
   out in Latin letters (추추 in 굽네 추추 치킨). A line mostly of unknown
   syllables (a sentence about the dish) is not read at all. A TYPED line
   (`typed: true`: text a person wrote, a Kakao menu or a cafeteria's page)
   gets no misread strokes, keeps its Latin words and weights (200g), and
   keeps a lone syllable the photo reader would drop as a speck.

   MENU_CORE_VERSION goes up whenever what this file does changes, so the
   bundle's version changes with it. */

export const MENU_CORE_VERSION = 3;

/** The form a noun takes as the first part of a compound in German and
 *  Danish, where it is not the bare word (Ei -> Eier-suppe, æg -> ægge-suppe). */
const LINKING: Record<string, Record<string, string>> = {
  de: {
    ei: "eier", ente: "enten", schwein: "schweine", rind: "rinder", krabbe: "krabben", krake: "kraken", pilze: "pilz",
    nudeln: "nudel", venusmuscheln: "venusmuschel", miesmuscheln: "miesmuschel", olive: "oliven", zitrone: "zitronen",
    erdbeere: "erdbeer", schokolade: "schokoladen", soße: "soßen", perillablätter: "perillablatt", garnelen: "garnelen",
    zwiebelringe: "zwiebelring", hühnermägen: "hühnermagen", reiskuchen: "reiskuchen",
  },
  da: {
    æg: "ægge", kylling: "kyllinge", fisk: "fiske", lam: "lamme", and: "ande", ost: "oste", svin: "svine",
    svinekød: "svinekøds", oksekød: "oksekøds", skaldyr: "skaldyrs", grøntsager: "grøntsags", nudler: "nudle", rejer: "reje",
    muslinger: "musling", blåmuslinger: "blåmusling", bønnespirer: "bønnespire", flæsk: "flæske", perillablade: "perillablad",
    jordbær: "jordbær", fersken: "fersken", krabbe: "krabbe", østers: "østers", svampe: "svampe", citron: "citron", oliven: "oliven",
  },
};

/** German words that are foreign names: they hyphenate (Udon-Suppe, Kimchi-Eintopf) where German's own nouns close. */
const FOREIGN_DE: ReadonlySet<string> = new Set([
  "Udon", "Kimchi", "Bulgogi", "Tteokbokki", "Ramyeon", "Kkanpung", "Soju", "Matcha", "Teriyaki", "Wasabi", "Americano",
  "Espresso", "Cappuccino", "Latte", "Mokka", "Caffè", "Highball", "Gratin", "Cheddar", "Mozzarella", "Mayo", "Smoothie",
  "Topping", "Premium", "Curry", "Barbecue", "Cola", "Tofu", "Steak", "Kombi", "Bibimbap", "Hallabong",
]);

/** A name in every language the dictionary holds, Korean included. */
export type Names = Record<string, string>;

export type CoreDish = { id: string; ko: string; cat?: string | null; names: Names; aliases: readonly string[] };

/** A word a line is built from. A counter (조각, 인분) takes the number in
 *  front of it and has a plural; a brand keeps its own spelling. */
export type CoreTerm = { ko: string; also: readonly string[]; names: Names; kind: "term" | "brand" | "counter"; many?: Names };

/** A word that is a whole line on its own (사리, 콜라, 포장). */
export type CoreWord = { ko: string; also?: readonly string[]; names: Names };

/** Where a word goes when a line is said in another language: Korean puts
 *  how a thing is cooked after it (장각구이, whole leg grilled) and 추가
 *  (extra) after what is added. */
export type Role = "cooked" | "extra";

export type MenuDict<D extends CoreDish = CoreDish, W extends CoreWord = CoreWord> = {
  /** The languages a line is said in, Korean among them (it is the line as
   *  the dictionary spells it). */
  langs: readonly string[];
  dishes: readonly D[];
  terms: readonly CoreTerm[];
  words: readonly W[];
  /** Printed sizes (대, 곱빼기), said after the name: no Korean. */
  sizes: Record<string, Names>;
  /** English words a menu prints beside its Korean, as the Korean term they
   *  are ("crispy" is 바사삭). */
  englishAlso: Record<string, string>;
  roles: Record<string, Role>;
  /** Completes a line's names once said: the app writes its Traditional
   *  Chinese from the Chinese. */
  fill?: (names: Names) => Names;
};

export type Gloss<D extends CoreDish = CoreDish> = {
  names: Names;
  /** The dish the line names, when one of its words is a whole dish. */
  dish: D | null;
  /** Share of the line's syllables a known word covers. */
  coverage: number;
  /** The runs nothing knew, spelled out in Latin letters in the names. */
  unknown: string[];
};

export type NameMatch<D extends CoreDish = CoreDish, W extends CoreWord = CoreWord> = {
  dish: D | null;
  word: W | null;
  exact: boolean;
  spelled: string | null;
  /** How the dish was found: the whole name, at its end (the head of a
   *  compound: 손칼국수 is 칼국수) or somewhere inside it. */
  at?: "whole" | "tail" | "inside";
};

/** A typed line, read: what it is called in every language, and how. */
export type LineReading<D extends CoreDish = CoreDish, W extends CoreWord = CoreWord> = {
  /** The line as read, spaces tidied. */
  text: string;
  names: Names | null;
  dish: D | null;
  word: W | null;
  /** dish | word | gloss: read whole. half: read, with a name nothing knew
   *  spelled out, or a dish found at the end of a longer name. unread:
   *  nothing to say. latin: no Korean in it to read. */
  kind: "dish" | "word" | "gloss" | "half" | "unread" | "latin";
  unknown: string[];
};

export type ReaderOptions = {
  /** Text a person typed, not a photo's reading: no misread strokes. */
  typed?: boolean;
};

/* ---------- how far apart two names look (was lib/dishes/menuCost.ts) ---------- */

function jamo(c: string): [number, number, number] {
  const v = c.charCodeAt(0) - 0xac00;
  return [Math.floor(v / 588), Math.floor((v % 588) / 28), v % 28];
}

/* Jamo the recogniser mistakes for each other on a menu, by index in the
   Unicode syllable block: a doubled or aspirated consonant for its plain one
   (ㅂ ㅃ ㅍ), a vowel for the one with an extra tick (ㅐ ㅔ, ㅗ ㅛ) or with
   its tick lost or turned (ㅏ ㅣ in 순실 for 순살, ㅗ ㅜ in 곱네 for 굽네, both
   off printed menus), a final box for a final ring (ㅁ ㅂ ㅇ ㄹ). */
const INITIAL_SETS = [[0, 1, 15], [3, 4, 16], [7, 8, 17], [12, 13, 14], [9, 10], [11, 18], [6, 7]];
const VOWEL_SETS = [[1, 5], [3, 7], [8, 12], [13, 17], [0, 2], [4, 6], [10, 11, 15], [9, 14], [13, 18], [8, 13], [0, 20]];
const FINAL_SETS = [[16, 17, 21, 8], [1, 2, 24], [19, 20], [7, 25], [4, 6], [0, 21]];

function confusable(sets: number[][], a: number, b: number): boolean {
  return sets.some((set) => set.includes(a) && set.includes(b));
}

/** What a jamo the recogniser confuses with another costs, against a whole
 *  wrong one. */
export const CONFUSED = 0.4;

/** How different two syllables look: a third for each of the initial, the
 *  vowel and the final that differs, and less than that where the two are
 *  ones the recogniser mixes up. */
export function syllableCost(a: string, b: string): number {
  if (a === b) return 0;
  const x = jamo(a);
  const y = jamo(b);
  const part = (sets: number[][], i: number) => (x[i] === y[i] ? 0 : confusable(sets, x[i], y[i]) ? CONFUSED : 1);
  return (part(INITIAL_SETS, 0) + part(VOWEL_SETS, 1) + part(FINAL_SETS, 2)) / 3;
}

/** How far two names are apart, the whole of one against the whole of the
 *  other: a syllable read wrong costs what syllableCost() says, one missing
 *  or extra costs one. */
export function nameCost(a: string, b: string): number {
  const A = [...a];
  const B = [...b];
  let prev = Array.from({ length: B.length + 1 }, (_, j) => j);
  for (let i = 1; i <= A.length; i++) {
    const cur = [i];
    for (let j = 1; j <= B.length; j++) cur[j] = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + syllableCost(A[i - 1], B[j - 1]));
    prev = cur;
  }
  return prev[B.length];
}

/** The cheapest way to find `pattern` inside `text`, anything before or
 *  after it in `text` free: the cost, and where in `text` it ends. */
export function findIn(pattern: string, text: string): { cost: number; end: number; start: number } {
  const m = pattern.length;
  const n = text.length;
  let prev = new Float64Array(n + 1);
  let prevStart = Int32Array.from({ length: n + 1 }, (_, j) => j);
  for (let i = 1; i <= m; i++) {
    const cur = new Float64Array(n + 1);
    const curStart = new Int32Array(n + 1);
    cur[0] = i;
    curStart[0] = 0;
    for (let j = 1; j <= n; j++) {
      const sub = prev[j - 1] + syllableCost(pattern[i - 1], text[j - 1]);
      const del = prev[j] + 1;
      const ins = cur[j - 1] + 1;
      if (sub <= del && sub <= ins) {
        cur[j] = sub;
        curStart[j] = prevStart[j - 1];
      } else if (del <= ins) {
        cur[j] = del;
        curStart[j] = prevStart[j];
      } else {
        cur[j] = ins;
        curStart[j] = curStart[j - 1];
      }
    }
    prev = cur;
    prevStart = curStart;
  }
  let best = { cost: Infinity, end: n, start: 0 };
  for (let j = 0; j <= n; j++) {
    // Ties go to the later end: the head of a compound is its last part.
    if (prev[j] <= best.cost) best = { cost: prev[j], end: j, start: prevStart[j] };
  }
  return best;
}

/** How many misread strokes a name of `len` syllables may carry: in two,
 *  one stroke of the kind the recogniser mixes up and nothing else (냉면 and
 *  밀면 are a real stroke apart), one in three, two in four, a syllable's
 *  worth in five or six and a little more after that. */
export function allowed(len: number): number {
  if (len <= 2) return CONFUSED / 3 + 0.001;
  if (len === 3) return 0.34;
  if (len === 4) return 0.67;
  return len <= 6 ? 1 : 1.34;
}

/* ---------- small things the reader needs, kept here so it imports nothing ---------- */

/** One spelling, with case, spaces, hyphens and the middle dot folded away,
 *  so "Kimchi jjigae", "kimchi-jjigae" and "김치 찌개" all meet (the same
 *  fold as lib/dishes/index.ts foldDishName). */
export function foldName(s: string): string {
  return s.normalize("NFC").toLowerCase().replace(/[\s\-‐·・'’.,!?]/g, "");
}

/* Revised Romanization syllable by syllable, no sound changes: the same
   mapping as lib/koreanRomanize.ts (scripts/check-menu-share.mjs compares
   every syllable). */
const RR_INITIAL = ["g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s", "ss", "", "j", "jj", "ch", "k", "t", "p", "h"];
const RR_MEDIAL = ["a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa", "wae", "oe", "yo", "u", "wo", "we", "wi", "yu", "eu", "ui", "i"];
const RR_FINAL = ["", "k", "k", "k", "n", "n", "n", "t", "l", "k", "m", "l", "l", "l", "p", "l", "m", "p", "p", "t", "t", "ng", "t", "t", "k", "t", "p", "t"];

export function romanize(text: string): string {
  let out = "";
  for (const ch of text) {
    const code = ch.codePointAt(0)!;
    if (code < 0xac00 || code > 0xd7a3) {
      out += ch;
      continue;
    }
    const offset = code - 0xac00;
    out += RR_INITIAL[Math.floor(offset / 588)] + RR_MEDIAL[Math.floor((offset % 588) / 28)] + RR_FINAL[offset % 28];
  }
  return out.charAt(0).toUpperCase() + out.slice(1);
}

/** The languages written without spaces between words or before a unit. */
const CJK = new Set(["ko", "zh", "zh-hant", "ja"]);
const PLURAL_RULES = new Map<string, Intl.PluralRules>();

/** Whether a count takes the singular: French, Spanish and German by their
 *  own rules (French says 0 and 1 arrêt), the rest only at exactly 1 (the
 *  same as lib/i18n/units.ts isSingular). */
function isSingular(n: number, lang: string): boolean {
  if (lang !== "fr" && lang !== "es" && lang !== "de") return n === 1;
  let rules = PLURAL_RULES.get(lang);
  if (!rules) {
    rules = new Intl.PluralRules(lang);
    PLURAL_RULES.set(lang, rules);
  }
  return rules.select(n) === "one";
}

/** "4 pieces", "4块" (lib/i18n/units.ts countLabel). */
export function countSay(n: number, lang: string, words: { one: string; many: string }): string {
  const unit = isSingular(n, lang) ? words.one : words.many;
  return CJK.has(lang) ? `${n}${unit}` : `${n} ${unit}`;
}

/** French, Spanish, German, Indonesian and Malay put the thing itself first
 *  and what kind after it (poulet frit sans os, ayam goreng tanpa tulang),
 *  the Korean order turned round. */
const HEAD_FIRST = new Set(["fr", "es", "de", "id", "ms"]);

/** Chinese and Japanese put words side by side without a space. */
const TIGHT = new Set(["zh", "zh-hant", "ja"]);

const SYLLABLE = /[가-힣]/;

/** Nouns a Korean dish name ends in. A dish found inside a menu name has to
 *  end where one of these does, or it is the front of a different dish:
 *  냉국 (cold soup) is in 냉국수 (cold noodles), and 냉국수 is noodles. */
const HEADS = ["국수", "냉면", "만두", "국밥", "덮밥", "볶음", "찌개", "전골", "라면", "우동", "짬뽕", "짜장", "김밥", "비빔"];

function cutsAHead(s: string, end: number): boolean {
  for (const h of HEADS) {
    for (let p = s.indexOf(h); p >= 0; p = s.indexOf(h, p + 1)) if (p < end && end < p + h.length) return true;
  }
  return false;
}

/** What a dish of each kind usually costs, in won, wide: only a price far
 *  outside it says a reading is the wrong dish (공깃밥 is a thousand won,
 *  a bowl of rice with something on it is not). */
const PRICE_RANGE: Record<string, [number, number]> = {
  stew: [5000, 60000],
  soup: [4000, 30000],
  rice: [3000, 25000],
  noodles: [3000, 25000],
  grill: [6000, 80000],
  jeon: [4000, 40000],
  banchan: [1000, 20000],
  street: [1000, 15000],
  "chicken-anju": [5000, 50000],
  seafood: [6000, 120000],
  regional: [4000, 60000],
  sweets: [1000, 20000],
  drinks: [1000, 15000],
  world: [3000, 50000],
};
const DISH_PRICE: Record<string, [number, number]> = { gonggibap: [500, 3000] };

function capitalise(s: string): string {
  return s ? s[0].toLocaleUpperCase() + s.slice(1) : s;
}

/** Words side by side: a space between them, or none in Chinese and
 *  Japanese, except between two words in Latin letters (Goobne Chuchu). */
function join(words: string[], tight: boolean): string {
  let s = "";
  for (const w of words) {
    if (!s) s = w;
    else s += !tight || (/[A-Za-z]$/.test(s) && /^[A-Za-z]/.test(w)) ? ` ${w}` : w;
  }
  return s;
}

/** A word that is not first in its line: a dish's own name is written as a
 *  sentence starts (Spicy braised chicken), and mid-line it is not. German
 *  keeps the capital its nouns always have. */
function inner(w: string, lang: string): string {
  if (lang === "de") return w;
  return /^[A-Z][a-z]/.test(w) ? w[0].toLowerCase() + w.slice(1) : w;
}

/** Letters apart, by edits (Levenshtein). */
function edits(a: string, b: string): number {
  let prev = Array.from({ length: b.length + 1 }, (_, j) => j);
  for (let i = 1; i <= a.length; i++) {
    const cur = [i];
    for (let j = 1; j <= b.length; j++) cur[j] = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
    prev = cur;
  }
  return prev[b.length];
}

/* ---------- the reader ---------- */

type Entry<D> = { name: string; names: Names; kind: "term" | "brand" | "dish"; dish?: D; role?: Role };

/** One stretch of a line: a known word, or syllables nothing knows. */
type Part<D> =
  | { kind: "term" | "brand" | "dish"; names: Names; dish?: D; role?: Role; len: number; cost: number; ko: string }
  | { kind: "unknown"; ko: string };

/** A line, as the pieces it is printed in: words, a count with its counter
 *  (4조각), the menu's own brackets, slashes and plus signs, and in a typed
 *  line its Latin words and weights. */
type Token<D> =
  | { t: "word"; parts: Part<D>[] }
  | { t: "count"; n: number; counter: CoreTerm }
  | { t: "num"; text: string }
  | { t: "latin"; text: string }
  | { t: "sep"; c: "/" | "+" | "&" }
  | { t: "open" }
  | { t: "close" };

export type MenuReader<D extends CoreDish = CoreDish, W extends CoreWord = CoreWord> = {
  /** The line put together from the words it is built from, in every
   *  language, or null when too little of it is known to say what it is.
   *  `near`: the words the rest of the menu spells out (wordsOnBoard). */
  gloss(text: string, near?: ReadonlySet<string>): Gloss<D> | null;
  /** The words the dictionary knows (two syllables or more) that a menu's
   *  lines spell out exactly, for gloss()'s `near`. */
  wordsOnBoard(lines: string[]): Set<string>;
  /** A line's Korean with each word the dictionary found in it spelled the
   *  way the dictionary spells it (파우너 as 파우더). */
  spelledOut(text: string): string;
  /** An English line printed on the menu, in every language, or null when no
   *  word in it is a food word. */
  glossEnglish(text: string): Names | null;
  /** The dish a piece of text names, by any of its names in any language. */
  matchDish(text: string): D | null;
  /** The dish or menu word a menu name is, or null. */
  matchName(text: string, price?: number | null): NameMatch<D, W> | null;
  /** Every Korean name of every dish, folded. */
  hangulNames(): { name: string; dish: D }[];
  /** Whether `price` is one a dish of its kind is sold for. */
  plausiblePrice(dish: D, price: number | null | undefined): boolean;
  /** A typed line (a Kakao menu's, a cafeteria page's) read whole. */
  readLine(text: string): LineReading<D, W>;
};

export function createMenuReader<D extends CoreDish, W extends CoreWord>(dict: MenuDict<D, W>, opts: ReaderOptions = {}): MenuReader<D, W> {
  const typed = !!opts.typed;
  /** A typed line has no misread strokes: only the spelling itself. */
  const allow = (len: number) => (typed ? 0 : allowed(len));

  let lexicon: Entry<D>[] | null = null;
  let counters: Map<string, CoreTerm> | null = null;
  let byName: Map<string, D> | null = null;
  let names: { name: string; dish: D }[] | null = null;
  let words: { name: string; word: W }[] | null = null;
  let english: Map<string, CoreTerm> | null = null;
  const memo = new Map<string, Gloss<D> | null>();

  function entries(): Entry<D>[] {
    if (lexicon) return lexicon;
    const out: Entry<D>[] = [];
    const seen = new Set<string>();
    for (const t of dict.terms) {
      if (t.kind === "counter") continue;
      for (const n of [t.ko, ...t.also]) {
        const name = foldName(n);
        if (!/^[가-힣]+$/.test(name) || seen.has(name)) continue;
        seen.add(name);
        out.push({ name, names: t.names, kind: t.kind === "brand" ? "brand" : "term", role: dict.roles[t.ko] });
      }
    }
    // Dish names after the terms: a term spelled like a dish (갈비, 라면) keeps
    // the term's plainer meaning, and a longer dish name still wins by length.
    for (const dish of dict.dishes) {
      for (const n of new Set([dish.ko, ...dish.aliases].map(foldName))) {
        if (!/^[가-힣]{2,}$/.test(n) || seen.has(n)) continue;
        seen.add(n);
        out.push({ name: n, names: dish.names, kind: "dish", dish });
      }
    }
    lexicon = out;
    return out;
  }

  function counterMap(): Map<string, CoreTerm> {
    counters ??= new Map(dict.terms.filter((t) => t.kind === "counter").map((t) => [t.ko, t]));
    return counters;
  }

  /** The cheapest cut of a run of syllables into known words. Each known
   *  word scores its length less what its misread strokes cost and a little
   *  for being one more word, so 닭볶음탕 beats 닭 + 볶음 + 탕; a syllable
   *  nothing covers scores below any word. */
  function segment(s: string, near?: ReadonlySet<string>): Part<D>[] {
    const n = s.length;
    const best: { score: number; parts: Part<D>[] }[] = Array.from({ length: n + 1 }, () => ({ score: -Infinity, parts: [] }));
    best[0] = { score: 0, parts: [] };
    const lex = entries();
    for (let i = 0; i < n; i++) {
      const here = best[i];
      if (here.score === -Infinity) continue;
      const take = (j: number, score: number, part: Part<D>) => {
        if (score > best[j].score) best[j] = { score, parts: [...here.parts, part] };
      };
      // Nothing known starts here: one syllable on its own.
      take(i + 1, here.score - 0.7, { kind: "unknown", ko: s[i] });
      for (const e of lex) {
        const L = e.name.length;
        // A one-syllable word is taken only as spelled: too many misreadings
        // of anything are one syllable off it. A syllable lost or gained costs
        // a whole one, which only a name of five or more may carry.
        // A word the rest of this menu spells out (바사삭 on every other line
        // of a chicken menu) is let off a little more: two strokes of one
        // syllable (바사스 for 바사삭).
        const limit = typed ? 0 : near?.has(e.name) && L >= 3 ? Math.max(allowed(L), 0.67) : allowed(L);
        for (const m of L === 1 ? [1] : limit >= 1 ? [L, L - 1, L + 1] : [L]) {
          if (i + m > n) continue;
          let cost = 0;
          if (m === L) {
            // Syllable against syllable, given up as soon as it is too far.
            for (let k = 0; k < L && cost <= limit; k++) {
              const a = e.name[k];
              const b = s[i + k];
              if (a !== b) cost += L === 1 ? Infinity : syllableCost(a, b);
            }
            if (cost > limit) continue;
          } else {
            cost = nameCost(e.name, s.slice(i, i + m));
            if (cost > limit) continue;
          }
          const piece = s.slice(i, i + m);
          take(i + m, here.score + m - cost * 1.5 - 0.25 - (e.kind === "dish" ? 0 : 0.01), { kind: e.kind, names: e.names, dish: e.dish, role: e.role, len: m, cost, ko: cost ? e.names.ko : piece });
        }
      }
    }
    // Runs of unknown syllables as one part each.
    const merged: Part<D>[] = [];
    for (const p of best[n].parts) {
      const last = merged[merged.length - 1];
      if (p.kind === "unknown" && last?.kind === "unknown") last.ko += p.ko;
      else merged.push(p.kind === "unknown" ? { ...p } : p);
    }
    return merged;
  }

  /** A photo's reading keeps numbers, Hangul and the menu's punctuation; a
   *  typed line keeps its weights (200g), a beef grade (1++) and Latin words
   *  too. */
  const PIECES = typed ? /\d\+\+?(?!\d)|\d+(?:\.\d+)?(?:kg|g|ml|mL|L|l|cc|cm|oz)(?![A-Za-z])|\d+(?:\.\d+)?|[가-힣]+|[A-Za-z][A-Za-z'’&.-]*|[()/+&]/g : /\d+(?:\.\d+)?|[가-힣]+|[()/+&]/g;

  function tokens(text: string, near?: ReadonlySet<string>): Token<D>[] {
    const out: Token<D>[] = [];
    const cmap = counterMap();
    const keys = [...cmap.keys()].sort((a, b) => b.length - a.length);
    const raw = text.normalize("NFC").match(PIECES) ?? [];
    for (let i = 0; i < raw.length; i++) {
      let r = raw[i];
      if (/^\d/.test(r)) {
        const next = raw[i + 1];
        const counter = /^\d+(?:\.\d+)?$/.test(r) && next ? keys.find((k) => next.startsWith(k)) : undefined;
        if (counter) {
          out.push({ t: "count", n: Number(r), counter: cmap.get(counter)! });
          r = next.slice(counter.length);
          i++;
          if (!r) continue;
        } else {
          out.push({ t: "num", text: r });
          continue;
        }
      }
      if (r === "(") out.push({ t: "open" });
      else if (r === ")") out.push({ t: "close" });
      else if (r === "/" || r === "+" || r === "&") out.push({ t: "sep", c: r });
      else if (/^[A-Za-z]/.test(r)) out.push({ t: "latin", text: r });
      else out.push({ t: "word", parts: segment(r, near) });
    }
    return out;
  }

  /** A run of syllables nothing knows, as a name in Latin letters. */
  const asName = (ko: string) => capitalise(romanize(ko));

  /** German and Danish write a plain noun into the next one, in its linking
   *  form (Eier + suppe, ægge + suppe): the form is looked up by the
   *  word the dictionary says, where it differs from the bare word. German
   *  closes its own nouns and hyphenates a foreign name (Udon-Suppe); Danish
   *  closes everything it knows and hyphenates a name it does not (Jeopsi-bulgogi). */
  function compound(run: Part<D>[], lang: string, word: (p: Part<D>) => string): string {
    const known = (p: Part<D>) => p.kind !== "unknown";
    // German closes only the last pair (Rinderlende-Schweineschnitzel, Pilz-Rindfleischsuppe): the nouns before it are a list.
    const closes = (a: Part<D>, b: Part<D>, last: boolean) => (lang === "da" ? known(a) && known(b) && !/\s/.test(word(b)) : last && known(a) && known(b) && !FOREIGN_DE.has(word(a)) && !FOREIGN_DE.has(word(b)));
    let s = word(run[0]);
    for (let i = 1; i < run.length; i++) {
      const prev = word(run[i - 1]);
      const cur = word(run[i]);
      if (closes(run[i - 1], run[i], i === run.length - 1)) {
        const form = LINKING[lang]?.[prev.toLowerCase()];
        if (form) s = s.slice(0, s.length - prev.length) + (prev[0] === prev[0].toUpperCase() ? form[0].toUpperCase() + form.slice(1) : form);
        s += cur[0].toLowerCase() + cur.slice(1);
      } else s += "-" + (lang === "da" ? cur.toLowerCase() : cur);
    }
    return s;
  }

  /** One run of words in one language. Vietnamese, French, Spanish, German,
   *  Indonesian and Malay put the word that says what it is first and what
   *  kind after (gà rán, poulet frit, ayam goreng), so the run is turned
   *  round; the other languages keep the Korean order. How it is cooked and
   *  "extra" move as the roles say, and a brand leads everywhere but in
   *  Vietnamese. */
  function sayRun(parts: Part<D>[], lang: string): string {
    if (lang === "ko") return parts.map((p) => p.ko).join("");
    const tight = TIGHT.has(lang);
    const word = (p: Part<D>) => (p.kind === "unknown" ? asName(p.ko) : p.names[lang]);
    const roleOf = (p: Part<D>) => (p.kind === "unknown" ? undefined : p.role);
    const brands = parts.filter((p) => p.kind === "brand");
    let rest = parts.filter((p) => p.kind !== "brand");
    const cooked = rest.length > 1 ? rest.filter((p) => roleOf(p) === "cooked") : [];
    const extra = rest.length > 1 ? rest.filter((p) => roleOf(p) === "extra") : [];
    rest = rest.filter((p) => !cooked.includes(p) && !extra.includes(p));
    // A plain noun standing before another (계란 탕, egg soup) is a modifier
    // that German and Danish write INTO the noun (Ei-Suppe, ægsuppe), and
    // French and Spanish after "de" (soupe d’œuf, sopa de huevo). The
    // dictionary marks a noun by the capital its German name has, and an
    // adjective (frisch, gewürzt), a phrase or a role word by the lack of one.
    const noun = (p: Part<D>) => (p.kind === "unknown" ? !/\s/.test(word(p)) : p.kind !== "brand" && !p.role && /^[A-ZÄÖÜ][^\s(),/]*$/.test(p.names.de ?? ""));
    const made = (w: string): Part<D> => ({ kind: "term", names: { [lang]: w }, len: 0, cost: 0, ko: "" });
    if (lang === "de" || lang === "da") {
      let k = rest.length;
      while (k > 0 && noun(rest[k - 1])) k--;
      // Not when one word is inside its neighbour (Hähnchen, Hähnchenstreifen): the line says it twice already.
      const twice = (a: Part<D>, b: Part<D>) => {
        const [x, y] = [word(a).toLowerCase(), word(b).toLowerCase()].sort((m, n) => m.length - n.length);
        return y.includes(x);
      };
      if (rest.length - k >= 2 && !rest.slice(k + 1).some((x, i) => twice(rest[k + i], x))) {
        rest = [...rest.slice(0, k), made(compound(rest.slice(k), lang, word))];
      }
    } else if (lang === "fr" || lang === "es") {
      const body = [...rest].reverse();
      if (body.length >= 2 && noun(body[0]) && noun(body[1]) && body[0].kind !== "unknown" && body[1].kind !== "unknown") {
        const next = inner(word(body[1]), lang);
        const de = lang === "fr" && /^[aeiouyàâéèêëîïôœùû]/i.test(next) ? "d’" : "de ";
        rest = [made(`${word(body[0])} ${de}${next}`), ...body.slice(2)].reverse();
      }
    }
    let order: Part<D>[];
    if (lang === "vi") {
      const body = [...rest].reverse();
      order = [...extra, ...body.slice(0, 1), ...cooked, ...body.slice(1), ...brands];
    } else if (HEAD_FIRST.has(lang)) {
      // "Extra" stands in front of what is added (supplément fromage).
      const body = [...rest].reverse();
      order = [...brands, ...extra, ...body.slice(0, 1), ...cooked, ...body.slice(1)];
    } else if (lang === "ja") order = [...brands, ...rest, ...cooked, ...extra];
    else order = [...brands, ...extra, ...cooked, ...rest];
    const said = order.map((p, i) => (i && p.kind === "dish" ? inner(word(p), lang) : word(p)));
    // Two words meaning the same thing side by side (닭 치킨) say it once.
    return join(
      said.filter((w, i) => w !== said[i - 1]),
      tight,
    );
  }

  /** A whole line in one language, its brackets, counts and separators kept. */
  function say(line: Token<D>[], lang: string): string {
    const tight = TIGHT.has(lang) || lang === "ko";
    // Words the menu prints apart (양념 순살 치킨) are one run in a language
    // that turns the run round, or the head would stay last (poulet sans os
    // mariné, not mariné sans os poulet).
    const toks: Token<D>[] = [];
    for (const tok of line) {
      const prev = toks[toks.length - 1];
      if (HEAD_FIRST.has(lang) && tok.t === "word" && prev?.t === "word") toks[toks.length - 1] = { t: "word", parts: [...prev.parts, ...tok.parts] };
      else toks.push(tok);
    }
    const out: string[] = [];
    toks.forEach((tok, i) => {
      if (tok.t === "word") out.push(sayRun(tok.parts, lang));
      else if (tok.t === "count") {
        const said = lang === "ko" ? `${tok.n}${tok.counter.ko}` : countSay(tok.n, lang, { one: tok.counter.names[lang], many: tok.counter.many![lang] });
        // Straight after a name (삼겹살 2인분) the count reads as an aside.
        out.push(toks[i - 1]?.t === "word" && lang !== "ko" ? `(${said})` : said);
      } else if (tok.t === "num" || tok.t === "latin") out.push(tok.text);
      else if (tok.t === "sep") out.push(tight ? tok.c : ` ${tok.c} `);
      else if (tok.t === "open") out.push(tight ? "(" : " (");
      else out.push(")");
    });
    // Spaces only between words: none just inside a bracket or around a
    // separator's own spaces.
    let s = "";
    for (const piece of out) {
      const needsSpace = !tight && s && !/[\s(]$/.test(s) && !/^[\s)]/.test(piece);
      s += (needsSpace ? " " : "") + piece;
    }
    s = s.replace(/\(\s+/g, "(").replace(/\s+\)/g, ")").replace(/\s{2,}/g, " ").trim();
    return CJK.has(lang) ? s : capitalise(s);
  }

  function build(text: string, near?: ReadonlySet<string>): Gloss<D> | null {
    let toks = tokens(text, near);
    if (!typed) {
      // The same at the scale of the line: one unknown syllable as the first or
      // last piece of a longer line (곱네추추 2세트 또, the 또 a misread "(SET)").
      const lone = (tok: Token<D> | undefined) => tok?.t === "word" && tok.parts.length === 1 && tok.parts[0].kind === "unknown" && tok.parts[0].ko.length === 1;
      if (toks.length > 1 && lone(toks[toks.length - 1])) toks = toks.slice(0, -1);
      if (toks.length > 1 && lone(toks[0])) toks = toks.slice(1);
      // A stray syllable in front of a word the reading already got a stroke
      // wrong of is a speck or a lost bracket read as a letter (브손살 for 순살):
      // dropped. In front of a word read right it may be part of the name.
      for (const tok of toks) {
        if (tok.t !== "word" || tok.parts.length < 2) continue;
        const [first, next] = tok.parts;
        if (first.kind === "unknown" && first.ko.length === 1 && next.kind !== "unknown" && next.cost > 0) tok.parts = tok.parts.slice(1);
      }
    }
    let total = 0;
    let known = 0;
    let longest = 0;
    let unknownRun = 0;
    let unknownRuns = 0;
    let loose = false;
    let dish: D | null = null;
    let anyWord = false;
    const unknown: string[] = [];
    for (const tok of toks) {
      if (tok.t === "count") {
        anyWord = true;
        // A count says as much as a word of two syllables.
        total += 2;
        known += 2;
        continue;
      }
      if (tok.t !== "word") continue;
      for (const p of tok.parts) {
        if (p.kind === "unknown") {
          total += p.ko.length;
          unknownRun = Math.max(unknownRun, p.ko.length);
          unknownRuns++;
          unknown.push(p.ko);
          // One syllable nothing knows between known words is an ending or a
          // particle (바삭한, 쌀가루와): a sentence about the dish, not a name.
          if (p.ko.length === 1) loose = true;
        } else {
          anyWord = true;
          total += p.len;
          known += p.len;
          longest = Math.max(longest, p.len);
          if (p.kind === "dish" && (!dish || [...p.dish!.ko].length > [...dish.ko].length)) dish = p.dish!;
        }
      }
    }
    // Empty brackets and a bracket the reading lost its partner of.
    toks = toks.filter((tok, i) => !(tok.t === "open" && toks[i + 1]?.t === "close") && !(tok.t === "close" && toks[i - 1]?.t === "open"));
    let depth = 0;
    toks = toks.filter((tok) => {
      if (tok.t === "open") depth++;
      if (tok.t === "close") {
        if (!depth) return false;
        depth--;
      }
      return true;
    });
    while (depth-- > 0) toks.push({ t: "close" });
    if (!anyWord) return null;
    const coverage = total ? known / total : 1;
    // Mostly known, one short unknown stretch at most (a name), and at least
    // one real word (two syllables or a count) among the known ones.
    if (total && (coverage < 0.6 || unknownRun > 3 || unknownRuns > 1 || loose || (longest < 2 && !toks.some((t) => t.t === "count")))) return null;
    const said: Names = Object.fromEntries(dict.langs.map((l) => [l, say(toks, l)]));
    return { names: dict.fill ? dict.fill(said) : said, dish, coverage, unknown };
  }

  function gloss(text: string, near?: ReadonlySet<string>): Gloss<D> | null {
    const key = near?.size ? `${text}\u0000${[...near].join(",")}` : text;
    const hit = memo.get(key);
    if (hit !== undefined) return hit;
    const g = build(text, near);
    if (memo.size > 2000) memo.clear();
    memo.set(key, g);
    return g;
  }

  function wordsOnBoard(lines: string[]): Set<string> {
    const out = new Set<string>();
    const runs = lines.map((l) => [...l].filter((c) => /[가-힣]/.test(c)).join("")).filter((l) => l.length >= 2);
    for (const e of entries()) if (e.name.length >= 2 && runs.some((r) => r.includes(e.name))) out.add(e.name);
    return out;
  }

  function spelledOut(text: string): string {
    return (text.normalize("NFC").match(/[가-힣]+|[^가-힣]+/g) ?? []).map((r) => (/^[가-힣]/.test(r) ? segment(r).map((p) => p.ko).join("") : r)).join("");
  }

  function englishWords(): Map<string, CoreTerm> {
    if (english) return english;
    english = new Map();
    const byKo = new Map(dict.terms.map((t) => [t.ko, t]));
    for (const [en, ko] of Object.entries(dict.englishAlso)) {
      const t = byKo.get(ko);
      if (t) english.set(en, t);
    }
    return english;
  }

  /** A word the reading got a letter or two wrong of (cnspy for crispy),
   *  as the food word it is closest to, when only one is that close. */
  function spelled(key: string): string | null {
    if (key.length < 4) return null;
    const most = key.length >= 5 ? 2 : 1;
    let best: string | null = null;
    let bestD = Infinity;
    let tie = false;
    for (const w of englishWords().keys()) {
      if (Math.abs(w.length - key.length) > most) continue;
      const d = edits(key, w);
      if (d < bestD) [best, bestD, tie] = [w, d, false];
      else if (d === bestD) tie = true;
    }
    return best && bestD <= most && !tie ? best : null;
  }

  function glossEnglish(text: string): Names | null {
    const dictWords = englishWords();
    const words = text.trim().split(/\s+/).filter(Boolean);
    if (!words.length) return null;
    const parts = words.map((w) => {
      const key = w.toLowerCase().replace(/[^a-z-]/g, "");
      if (key === "korean") return { w, skip: true };
      const hit = dictWords.has(key) ? key : dictWords.has(key.replace(/-/g, "")) ? key.replace(/-/g, "") : spelled(key);
      if (!hit) return { w };
      // Put right in the reader's English, in the case it was printed in.
      const fixed = hit === key ? w : w === w.toUpperCase() ? hit.toUpperCase() : /^[A-Z]/.test(w) || /^[A-Z]/.test(words[0]) ? capitalise(hit) : hit;
      return { w: fixed, names: dictWords.get(hit)!.names };
    });
    if (!parts.some((p) => p.names)) return null;
    const out: Names = {};
    for (const l of dict.langs) {
      if (l === "en") {
        out.en = parts.map((p) => p.w).join(" ");
        continue;
      }
      const said = parts.filter((p) => !p.skip).map((p) => (p.names ? p.names[l] : p.w));
      const ordered = l === "vi" || HEAD_FIRST.has(l) ? said.reverse() : said;
      out[l] = join(
        ordered.filter((w, i) => w !== ordered[i - 1]),
        TIGHT.has(l),
      );
      if (!CJK.has(l)) out[l] = capitalise(out[l]);
    }
    return dict.fill ? dict.fill(out) : out;
  }

  function matchDish(text: string): D | null {
    if (!byName) {
      byName = new Map();
      for (const d of dict.dishes) {
        for (const a of [...d.aliases, ...Object.values(d.names), d.ko]) {
          const k = foldName(a);
          // The first dish to claim a spelling keeps it: the generic dish is
          // listed before a city's own version of it.
          if (k.length >= 2 && !byName.has(k)) byName.set(k, d);
        }
      }
    }
    return byName.get(foldName(text)) ?? null;
  }

  function hangulNames() {
    names ??= dict.dishes.flatMap((dish) =>
      [...new Set([dish.ko, ...dish.aliases].map(foldName))]
        .filter((n) => /^[가-힣]{2,}$/.test(n))
        .map((name) => ({ name, dish })),
    );
    return names;
  }

  function wordNames() {
    words ??= dict.words.flatMap((word) => [word.ko, ...(word.also ?? [])].map((n) => ({ name: foldName(n), word })));
    return words;
  }

  function plausiblePrice(dish: D, price: number | null | undefined): boolean {
    if (price == null) return true;
    const range = DISH_PRICE[dish.id] ?? (dish.cat ? PRICE_RANGE[dish.cat] : undefined);
    if (!range) return true;
    return price >= range[0] && price <= range[1];
  }

  /** The dish a menu name is, or null. A name that IS a dish (one misread
   *  stroke or so allowed) beats one that ends in a dish (손칼국수 is 칼국수),
   *  which beats one that holds a dish somewhere inside (수제비만두국 holds
   *  수제비); the longest dish name wins within each, and a dish whose usual
   *  price is far from the price beside the name loses a near tie. A name that
   *  is a menu word (사리, 콜라) is that word. "추가" (extra) after a name is the
   *  same thing ordered again. */
  function matchName(text: string, price?: number | null): NameMatch<D, W> | null {
    const all = [...text].filter((c) => SYLLABLE.test(c)).join("");
    if (all.length < 2) return null;
    const extra = all.length > 2 && all.endsWith("추가");
    const s = extra ? all.slice(0, -2) : all;
    const tail = extra ? "추가" : "";
    const direct = matchDish(s);
    if (direct) return { dish: direct, word: null, exact: true, spelled: s + tail, at: "whole" };
    let best: (NameMatch<D, W> & { score: number }) | null = null;
    for (const { name, word } of wordNames()) {
      // Typed text: the word as spelled, or not at all.
      if (typed && name !== s) continue;
      const cost = nameCost(name, s);
      if (cost > allow(name.length)) continue;
      const score = 100 + name.length * 4 - cost * 6;
      if (!best || score > best.score) best = { dish: null, word, exact: cost === 0, spelled: name + tail, score };
    }
    for (const { name, dish } of hangulNames()) {
      if (name.length > s.length + 1) continue;
      if (typed && !s.includes(name)) continue;
      const { cost, end, start } = findIn(name, s);
      if (cost > allow(name.length)) continue;
      const whole = start === 0 && end === s.length;
      const atTail = end === s.length;
      if (!atTail && cutsAHead(s, end)) continue;
      // Covering the whole name counts most, then being its head, then length.
      const score = (whole ? 100 : atTail ? 50 : 0) + name.length * 4 - cost * 6 - (plausiblePrice(dish, price) ? 0 : 3);
      if (!best || score > best.score) best = { dish, word: null, exact: whole && cost === 0, spelled: whole ? name + tail : null, score, at: whole ? "whole" : atTail ? "tail" : "inside" };
    }
    return best ? { dish: best.dish, word: best.word, exact: best.exact, spelled: best.spelled, ...(best.at ? { at: best.at } : {}) } : null;
  }

  /** A size printed after a typed name: 떡볶이 (대), 짜장면 곱빼기. */
  const sizeAfter = new RegExp(`^(.*[가-힣].*?)\\s*(?:[(\\[]\\s*(${Object.keys(dict.sizes).join("|")})\\s*[)\\]]|\\s(${Object.keys(dict.sizes).join("|")}))$`);

  function readLine(text: string): LineReading<D, W> {
    const line = text.normalize("NFC").replace(/\s+/g, " ").trim();
    const none: LineReading<D, W> = { text: line, names: null, dish: null, word: null, kind: "unread", unknown: [] };
    if (!SYLLABLE.test(line)) return { ...none, kind: "latin" };
    // A price printed with the name (6,000원, ₩6000) is not part of it.
    let body = line.replace(/[₩￦]\s*\d[\d,.]*|\d[\d,.]*\s*원/g, " ").replace(/\s+/g, " ").trim();
    let size = "";
    const sized = Object.keys(dict.sizes).length ? sizeAfter.exec(body) : null;
    if (sized) {
      body = sized[1];
      size = sized[2] ?? sized[3];
    }
    if (!SYLLABLE.test(body)) return none;
    const m = matchName(body, null);
    const whole = !!m && m.exact && (!!m.word || !!m.dish);
    const g = whole && !/\d/.test(body) ? null : gloss(body);
    // A dish found only inside a longer typed name is not what the line is.
    const tailDish = m?.dish && m.at !== "inside" ? m.dish : null;
    const dish = g ? g.dish : tailDish;
    const word = g ? null : (m?.word ?? null);
    const base = g?.names ?? dish?.names ?? word?.names ?? null;
    if (!base) return none;
    let said: Names = base;
    if (size) {
      said = { ...base, ko: `${base.ko}(${size})` };
      for (const l of Object.keys(base)) if (l !== "ko" && dict.sizes[size][l]) said[l] = `${base[l]} (${dict.sizes[size][l]})`;
    }
    // Only the dish's own name, put together: that dish.
    const justDish = !!g && !g.unknown.length && !!g.dish && g.names.en === g.dish.names.en;
    const half = g ? g.unknown.length > 0 : !!dish && !whole;
    return { text: line, names: said, dish, word, kind: half ? "half" : justDish ? "dish" : g ? "gloss" : dish ? "dish" : "word", unknown: g?.unknown ?? [] };
  }

  return { gloss, wordsOnBoard, spelledOut, glossEnglish, matchDish, matchName, hangulNames, plausiblePrice, readLine };
}
