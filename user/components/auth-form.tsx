"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";

import { useAuth } from "@/components/auth-provider";
import { ErrorText } from "@/components/ui";

export function AuthForm({ mode, googleError }: { mode: "login" | "signup"; googleError: string | null }) {
  const { login, signup, user, loading } = useAuth();
  const router = useRouter();
  const isSignup = mode === "signup";
  const [name, setName] = useState("");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState<string | null>(googleError);
  const [submitting, setSubmitting] = useState(false);

  useEffect(() => {
    if (!loading && user) router.replace("/overview");
  }, [loading, user, router]);

  async function onSubmit(event: React.FormEvent) {
    event.preventDefault();
    setSubmitting(true);
    setError(null);
    try {
      if (isSignup) {
        await signup(name.trim(), email.trim(), password);
      } else {
        await login(email.trim(), password);
      }
      router.replace("/overview");
    } catch (err) {
      setError(err instanceof Error ? err.message : "Authentication failed");
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <div className="login-page">
      <form className="login-card" onSubmit={onSubmit}>
        <div className="brand">
          <span className="brand-mark">MP</span>
          <div>
            <strong>Market Picks</strong>
            <span>Market intelligence</span>
          </div>
        </div>
        <h1>{isSignup ? "Create an account" : "Sign in"}</h1>
        <p>Access published LONG and SHORT signals with live price tracking.</p>

        {isSignup && (
          <label className="field">
            <span className="field-label">Name</span>
            <input
              value={name}
              onChange={(event) => setName(event.target.value)}
              autoComplete="name"
              maxLength={120}
              required
            />
          </label>
        )}
        <label className="field">
          <span className="field-label">Email</span>
          <input
            type="email"
            value={email}
            onChange={(event) => setEmail(event.target.value)}
            autoComplete={isSignup ? "email" : "username"}
            required
          />
        </label>
        <label className="field">
          <span className="field-label">Password</span>
          <input
            type="password"
            value={password}
            onChange={(event) => setPassword(event.target.value)}
            autoComplete={isSignup ? "new-password" : "current-password"}
            minLength={isSignup ? 8 : undefined}
            maxLength={256}
            aria-describedby={isSignup ? "password-hint" : undefined}
            required
          />
          {isSignup && <span className="signup-password-hint" id="password-hint">At least 8 characters</span>}
        </label>

        <ErrorText error={error} />

        <button className="btn full login-submit" disabled={submitting || loading} type="submit">
          {isSignup
            ? submitting ? "Creating account…" : "Sign up with email"
            : submitting ? "Signing in…" : "Sign in with email"}
        </button>
        <div className="login-divider">or</div>
        <a className="btn ghost full" href={isSignup ? "/api/auth/google?mode=signup" : "/api/auth/google"}>
          {isSignup ? "Sign up with Google" : "Continue with Google"}
        </a>
        <div className="auth-switch">
          {isSignup ? "Already have an account?" : "New to Market Picks?"}{" "}
          <Link href={isSignup ? "/login" : "/signup"}>{isSignup ? "Sign in" : "Create an account"}</Link>
        </div>
      </form>
    </div>
  );
}
