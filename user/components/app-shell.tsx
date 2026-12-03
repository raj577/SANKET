"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useEffect } from "react";

import { useAuth } from "./auth-provider";
import { Spinner } from "./ui";

const NAV = [
  { href: "/active", label: "Active Signals", icon: "active" },
  { href: "/history", label: "History", icon: "history" },
  { href: "/coach", label: "Trading Coach", icon: "coach" }
];

const TITLES: Record<string, string> = {
  "/active": "Active Signals",
  "/history": "Signal History",
  "/coach": "Trading Coach"
};

export function AppShell({ children }: { children: React.ReactNode }) {
  const { user, loading, logout } = useAuth();
  const router = useRouter();
  const pathname = usePathname();

  useEffect(() => {
    if (!loading && !user) router.replace("/login");
  }, [loading, user, router]);

  if (loading || !user) {
    return (
      <div className="center-screen">
        <Spinner label="Checking session" />
      </div>
    );
  }

  const title = pathname.startsWith("/signals/")
    ? "Pick details"
    : TITLES[pathname] || "Market Picks";

  return (
    <div className="shell">
      <a className="skip-link" href="#main-content">Skip to content</a>
      <header className="workspace-bar">
        <div className="workspace-bar-inner">
          <Link href="/active" className="brand workspace-brand">
            <span className="brand-mark" aria-hidden="true">MP</span>
            <strong>Market Picks</strong>
          </Link>
          <nav className="workspace-nav" aria-label="Main navigation">
            {NAV.map((item) => (
              <Link
                key={item.href}
                href={item.href}
                className="nav-link"
                aria-current={pathname === item.href ? "page" : undefined}
              >
                <span className={`nav-icon nav-icon-${item.icon}`} aria-hidden="true" />
                {item.label}
              </Link>
            ))}
          </nav>
          <div className="workspace-account">
            <div className="user-chip" title={user.email}>
              <span className="avatar" aria-hidden="true">{user.name.slice(0, 1).toUpperCase()}</span>
              <strong>{user.name}</strong>
            </div>
            <button
              className="btn ghost small"
              onClick={async () => {
                await logout();
                router.replace("/login");
              }}
            >
              Sign out
            </button>
          </div>
        </div>
      </header>
      <main className="main" id="main-content" tabIndex={-1}>
        <header className="topbar">
          <h1>{title}</h1>
          {pathname !== "/coach" && (
            <span className="topbar-note">FYERS prices <span aria-hidden="true">/</span> India Standard Time</span>
          )}
        </header>
        <div className="content">{children}</div>
      </main>
    </div>
  );
}
