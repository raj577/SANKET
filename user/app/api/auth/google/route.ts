import { createHash, randomBytes } from "node:crypto";

import {
  GOOGLE_CALLBACK_PATH,
  GOOGLE_LOGIN_COOKIE,
  GOOGLE_LOGIN_COOKIE_OPTIONS,
  googleLoginRedirect,
  userPortalOrigin
} from "@/lib/server/google-login";

export function GET(request: Request) {
  const mode = new URL(request.url).searchParams.get("mode") === "signup" ? "signup" : "login";
  const clientId = process.env.GOOGLE_CLIENT_ID;
  if (!clientId) return googleLoginRedirect(request, `/${mode}?google=unavailable`);

  const state = randomBytes(32).toString("base64url");
  const nonce = randomBytes(32).toString("base64url");
  const verifier = randomBytes(32).toString("base64url");
  const authorization = new URL("https://accounts.google.com/o/oauth2/v2/auth");
  authorization.search = new URLSearchParams({
    client_id: clientId,
    redirect_uri: new URL(GOOGLE_CALLBACK_PATH, userPortalOrigin(request)).href,
    response_type: "code",
    scope: mode === "signup" ? "openid email profile" : "openid email",
    prompt: "select_account",
    state,
    nonce,
    code_challenge: createHash("sha256").update(verifier).digest("base64url"),
    code_challenge_method: "S256"
  }).toString();

  const response = googleLoginRedirect(request, authorization.href);
  response.cookies.set(GOOGLE_LOGIN_COOKIE, [state, nonce, verifier, mode].join("."), {
    ...GOOGLE_LOGIN_COOKIE_OPTIONS,
    maxAge: 600
  });
  return response;
}
