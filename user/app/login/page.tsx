import { AuthForm } from "@/components/auth-form";
import { googleAuthError } from "@/lib/server/google-login";

export default async function LoginPage({
  searchParams
}: {
  searchParams: Promise<{ google?: string | string[] }>;
}) {
  const { google } = await searchParams;
  return <AuthForm mode="login" googleError={googleAuthError(google, "login")} />;
}
