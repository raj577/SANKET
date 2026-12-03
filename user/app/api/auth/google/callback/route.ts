import { NextRequest, NextResponse } from "next/server";

import {
  GOOGLE_LOGIN_COOKIE,
  GOOGLE_LOGIN_COOKIE_OPTIONS,
  googleLoginRedirect
} from "@/lib/server/google-login";
import { applySession, backendRequest, type TokenPair } from "@/lib/server/session";

const TRANSACTION = /^([\w-]{43})\.([\w-]{43})\.([\w-]{43})(?:\.(login|signup))?$/;

export async function GET(request: NextRequest) {
  function finish(path: string): NextResponse {
    const response = googleLoginRedirect(request, path);
    response.cookies.set(GOOGLE_LOGIN_COOKIE, "", { ...GOOGLE_LOGIN_COOKIE_OPTIONS, maxAge: 0 });
    return response;
  }

  const query = request.nextUrl.searchParams;
  const transaction = request.cookies.get(GOOGLE_LOGIN_COOKIE)?.value.match(TRANSACTION);
  const mode = transaction?.[4] === "signup" ? "signup" : "login";
  const failure = (reason: string) => finish(`/${mode}?google=${reason}`);
  if (!transaction || query.get("state") !== transaction[1]) {
    return failure("failed");
  }
  if (query.get("error") === "access_denied") return failure("cancelled");
  const code = query.get("code");
  if (!code) return failure("failed");

  const [, , nonce, codeVerifier] = transaction;
  try {
    const endpoint = mode === "signup" ? "/auth/user/google/signup" : "/auth/user/google";
    const upstream = await backendRequest(endpoint, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ code, nonce, code_verifier: codeVerifier })
    });
    if (upstream.status === 403) return failure("account");
    if (upstream.status === 409) return failure("existing");
    if (upstream.status >= 500) return failure("unavailable");
    if (!upstream.ok) return failure("failed");
    return applySession(finish("/overview"), (await upstream.json()) as TokenPair);
  } catch {
    return failure("unavailable");
  }
}
