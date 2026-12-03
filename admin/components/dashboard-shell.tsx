"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useEffect, useState } from "react";

import { useAuth } from "./auth-provider";
import { Spinner } from "./ui";

const NAV = [
  { label: "Operations", links: [
    { href: "/overview", label: "Overview", icon: "◈" },
    { href: "/scans", label: "Strategy runs", icon: "☰" },
    { href: "/candidates", label: "Candidate review", icon: "◎" },
    { href: "/signals", label: "Signals", icon: "↗" },
    { href: "/coach", label: "Trading Coach", icon: "✦" }
  ] },
  { label: "Reporting", links: [
    { href: "/performance", label: "Performance", icon: "▲" },
    { href: "/archives", label: "CSV archives", icon: "▤" }
  ] },
  { label: "Administration", links: [
    { href: "/users", label: "Users", icon: "◉" },
    { href: "/settings", label: "Settings", icon: "⚙" },
    { href: "/audit", label: "Audit log", icon: "⌘" }
  ] }
];

const TITLES: Record<string, string> = {
  "/overview": "Operations overview",
  "/scans": "Strategy runs",
  "/candidates": "Candidate review",
  "/signals": "Published picks",
  "/coach": "Trading Coach",
  "/performance": "Performance analysis",
  "/archives": "CSV archives",
  "/users": "Users",
  "/settings": "Settings",
  "/audit": "Audit log"
};

export function DashboardShell({ children }: { children: React.ReactNode }) {
  const { user, loading, logout } = useAuth();
  const router = useRouter();
  const pathname = usePathname();
  const [menuOpen, setMenuOpen] = useState(false);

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

  return (
    <div className="shell">
      <a className="skip-link" href="#main-content">Skip to content</a>
      <aside className="sidebar" data-expanded={menuOpen}>
        <div className="sidebar-header">
          <Link href="/overview" className="brand" onClick={() => setMenuOpen(false)}>
            <span className="brand-mark" aria-hidden="true">MP</span>
            <div>
              <strong>Market Picks</strong>
              <span>Admin console</span>
            </div>
          </Link>
          <button
            type="button"
            className="btn ghost menu-toggle"
            aria-expanded={menuOpen}
            aria-controls="admin-sidebar-content"
            onClick={() => setMenuOpen(!menuOpen)}
          >
            {menuOpen ? "Close menu" : "Menu"}
          </button>
        </div>
        <div className="sidebar-content" id="admin-sidebar-content">
          <nav aria-label="Admin navigation">
            {NAV.map((group) => (
              <div className="nav-group" key={group.label}>
                <p>{group.label}</p>
                {group.links.map((item) => (
                  <Link
                    key={item.href}
                    href={item.href}
                    className="nav-link"
                    aria-current={pathname === item.href ? "page" : undefined}
                    onClick={() => setMenuOpen(false)}
                  >
                    <span className="nav-icon" aria-hidden="true">{item.icon}</span>
                    {item.label}
                  </Link>
                ))}
              </div>
            ))}
          </nav>
          <div className="sidebar-foot">
            <div className="user-chip">
              <span className="avatar" aria-hidden="true">{user.name.slice(0, 1).toUpperCase()}</span>
              <div>
                <strong>{user.name}</strong>
                <span title={user.email}>{user.email}</span>
              </div>
            </div>
            <button
              className="btn ghost full"
              onClick={async () => {
                await logout();
                router.replace("/login");
              }}
            >
              Sign out
            </button>
          </div>
        </div>
      </aside>
      <main className="main" id="main-content" tabIndex={-1}>
        <header className="topbar">
          <h1>{TITLES[pathname] || "Admin"}</h1>
          {pathname !== "/coach" && <span className="topbar-note">India Standard Time</span>}
        </header>
        <div className="content">{children}</div>
      </main>
    </div>
  );
}
