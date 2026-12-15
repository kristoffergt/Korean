// The parts of own-login that decide things without the network, kept apart
// so they can be checked on their own (no Deno or Supabase imports here).
// Ported from Welcome Korea's lib/ownLogin.ts, rules unchanged.
//
// WHICH ACCOUNT: an existing account is joined by email ONLY where the
// provider vouches for the address. Kakao: its own "valid and verified" on
// the address. Naver: an @naver.com address, a mailbox Naver runs (any other
// address on a Naver account is whatever its owner typed). Any other address
// is "unverified", whether or not it has an account here, and a NEW account
// on it is refused the same way: one answer for both, so nobody learns from
// it whether an address has an account.

export type Provider = "kakao" | "naver";
export const PROVIDERS: Provider[] = ["kakao", "naver"];
export const isProvider = (p: unknown): p is Provider => p === "kakao" || p === "naver";

/** Registered with both providers exactly like this (root, trailing slash). */
export const REDIRECT_URI = "https://kristoffergt.com/";

/** The page makes it: own.<provider>.<web|app>.<hex>. */
export const STATE_RE = /^own\.(kakao|naver)\.(web|app)\.[0-9a-f]{32,64}$/;
export function stateFits(p: Provider, state: unknown): boolean {
  if (typeof state !== "string") return false;
  const m = STATE_RE.exec(state);
  return !!m && m[1] === p;
}

export type Keys = { id: string; secret: string };
export function keysFrom(get: (name: string) => string | undefined, p: Provider): Keys | null {
  const id = (p === "kakao" ? get("KAKAO_CLIENT_ID") : get("NAVER_CLIENT_ID"))?.trim();
  const secret = (p === "kakao" ? get("KAKAO_CLIENT_SECRET") : get("NAVER_CLIENT_SECRET"))?.trim();
  return id && secret ? { id, secret } : null;
}

/** The provider's own sign-in page. Kakao asks for the nickname and the
 *  email address and nothing else. */
export function authorizeUrl(p: Provider, keys: Keys, state: string): string {
  const url = new URL(p === "naver" ? "https://nid.naver.com/oauth2.0/authorize" : "https://kauth.kakao.com/oauth/authorize");
  url.searchParams.set("response_type", "code");
  url.searchParams.set("client_id", keys.id);
  url.searchParams.set("redirect_uri", REDIRECT_URI);
  url.searchParams.set("state", state);
  if (p === "kakao") url.searchParams.set("scope", "profile_nickname,account_email");
  return url.toString();
}

/** The body of the token request (form-encoded). Naver wants the state back,
 *  Kakao the redirect address. */
export function tokenBody(p: Provider, keys: Keys, code: string, state: string): URLSearchParams {
  return new URLSearchParams({
    grant_type: "authorization_code",
    client_id: keys.id,
    client_secret: keys.secret,
    code,
    ...(p === "naver" ? { state } : { redirect_uri: REDIRECT_URI }),
  });
}

export type Profile = {
  id: string;
  email: string | null;
  /** The provider vouches for this address. */
  emailTrusted: boolean;
  name: string | null;
  nickname: string | null;
};

const clean = (v: unknown) => (typeof v === "string" && v.trim() ? v.trim().slice(0, 200) : null);

/** Kakao's /v2/user/me. */
export function kakaoProfile(me: Record<string, unknown> | null): Profile | null {
  if (!me || me.id === undefined || me.id === null || me.id === "") return null;
  const account = me.kakao_account as
    | { email?: string; is_email_valid?: boolean; is_email_verified?: boolean; profile?: { nickname?: string } }
    | undefined;
  const email = clean(account?.email)?.toLowerCase() ?? null;
  return {
    id: String(me.id),
    email,
    emailTrusted: !!email && account?.is_email_valid === true && account?.is_email_verified === true,
    name: null,
    nickname: clean(account?.profile?.nickname),
  };
}

/** Naver keeps a foreigner's name surname first, in capitals ("TIEDEMANN
 *  KRISTOFFER"); turned round and written the usual way. */
export function naverName(v: string | null): string | null {
  if (!v || !/^[A-Z][A-Z'.-]*(\s+[A-Z][A-Z'.-]*)+$/.test(v)) return v;
  const [surname, ...given] = v.split(/\s+/);
  return [...given, surname].map((w) => w.toLowerCase().replace(/(^|[-'])\p{L}/gu, (m) => m.toUpperCase())).join(" ");
}

/** Naver's /v1/nid/me. */
export function naverProfile(me: Record<string, unknown> | null): Profile | null {
  if (!me || me.resultcode !== "00") return null;
  const r = me.response as { id?: string; email?: string; name?: string; nickname?: string } | undefined;
  if (!r?.id) return null;
  const email = clean(r.email)?.toLowerCase() ?? null;
  return { id: String(r.id), email, emailTrusted: !!email && email.endsWith("@naver.com"), name: naverName(clean(r.name)), nickname: clean(r.nickname) };
}

export type LoginError = "off" | "cancelled" | "failed" | "no_email" | "unverified";

/** What to do, from what the database said:
 *  `linked` = the account this provider account opened before (whatever its
 *  email is now), `byEmail` = the account that has the profile's address. */
export type Decision =
  | { kind: "linked"; userId: string }
  | { kind: "join"; userId: string }
  | { kind: "create" }
  | { kind: "refuse"; error: LoginError };

export function decide(profile: Profile, linked: string | null, byEmail: string | null): Decision {
  if (linked) return { kind: "linked", userId: linked };
  if (!profile.email) return { kind: "refuse", error: "no_email" };
  // Same answer whether or not the address has an account here.
  if (!profile.emailTrusted) return { kind: "refuse", error: "unverified" };
  if (byEmail) return { kind: "join", userId: byEmail };
  return { kind: "create" };
}

/** Kakao's unlink callback carries `Authorization: KakaoAK <admin key>`. */
export function kakaoHookAuthorized(header: string | null, adminKey: string | undefined): boolean {
  const want = adminKey?.trim();
  if (!want || !header) return false;
  const got = header.trim();
  const expected = "KakaoAK " + want;
  if (got.length !== expected.length) return false;
  let diff = 0;
  for (let i = 0; i < got.length; i++) diff |= got.charCodeAt(i) ^ expected.charCodeAt(i);
  return diff === 0;
}

/** The metadata a new account gets: what the provider called them (the page
 *  offers it as the display name, through the usual name checks), and the
 *  language and brand the sign-up happened in, as the email sign-up writes. */
export function newUserMetadata(profile: Profile, lang: unknown, brand: unknown): Record<string, string> {
  const meta: Record<string, string> = {};
  if (profile.name) meta.full_name = profile.name;
  if (profile.nickname) meta.nickname = profile.nickname;
  if (typeof lang === "string" && /^[a-zA-Z-]{2,8}$/.test(lang)) meta.locale = lang;
  meta.brand = brand === "ygsis" ? "ygsis" : "pt";
  return meta;
}
