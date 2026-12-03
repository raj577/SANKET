import { AuthForm } from "@/components/auth-form";
import { googleAuthError } from "@/lib/server/google-login";

export default async function SignupPage({
  searchParams
}: {
  searchParams: Promise<{ google?: string | string[] }>;
}) {
  const { google } = await searchParams;
  return <AuthForm mode="signup" googleError={googleAuthError(google, "signup")} />;
}
