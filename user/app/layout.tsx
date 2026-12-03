import type { Metadata } from "next";

import { AuthProvider } from "@/components/auth-provider";
import { StartupSplash } from "@/components/startup-splash";

import "./globals.css";

export const metadata: Metadata = {
  title: "Market Picks",
  description: "Track published picks and observed prices"
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body>
        <StartupSplash />
        <AuthProvider>{children}</AuthProvider>
      </body>
    </html>
  );
}
