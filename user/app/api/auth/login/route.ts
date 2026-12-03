import { NextRequest, NextResponse } from "next/server";

import { passwordSession, sameOrigin } from "@/lib/server/session";

export async function POST(request: NextRequest) {
  if (!sameOrigin(request)) {
    return NextResponse.json({ detail: "Invalid request origin" }, { status: 403 });
  }

  let payload: { email?: unknown; password?: unknown } | null;
  try {
    payload = await request.json();
  } catch {
    return NextResponse.json({ detail: "Invalid JSON body" }, { status: 400 });
  }
  if (
    typeof payload?.email !== "string" || !payload.email ||
    typeof payload?.password !== "string" || !payload.password
  ) {
    return NextResponse.json({ detail: "Email and password are required" }, { status: 422 });
  }

  return passwordSession("/auth/user/login", { email: payload.email, password: payload.password });
}
