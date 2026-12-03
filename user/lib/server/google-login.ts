import { NextResponse } from "next/server";

export const GOOGLE_CALLBACK_PATH = "/api/auth/google/callback";
export const GOOGLE_LOGIN_COOKIE = "sensibull_user_google";
export const GOOGLE_LOGIN_COOKIE_OPTIONS = {
  httpOnly: true,
  secure: process.env.NODE_ENV === "production",
  sameSite: "lax",
  path: GOOGLE_CALLBACK_PATH
} as const;

export function userPortalOrigin(request: Request): string {
  return process.env.APP_ORIGIN || new URL(request.url).origin;
}

export function googleLoginRedirect(request: Request, path: string): NextResponse {
  return NextResponse.redirect(new URL(path, userPortalOrigin(request)), {
    status: 303,
    headers: { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" }
  });
}

export function googleAuthError(error: string | string[] | undefined, mode: "login" | "signup"): string | null {
  switch (error) {
    case "account":
      return mode === "signup"
        ? "Use a Gmail or Google Workspace account, or sign up with email."
        : "Use the Gmail or Google Workspace address on your account, or create an account.";
    case "existing":
      return "An account already exists. Sign in using its original method.";
    case "cancelled":
      return "The Google request was cancelled.";
    case "failed":
      return "Google could not authenticate your account. Please try again.";
    case "unavailable":
      return "Google is unavailable. You can still continue with email.";
    default:
      return null;
  }
}
