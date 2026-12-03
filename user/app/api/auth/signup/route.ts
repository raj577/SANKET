import { NextRequest, NextResponse } from "next/server";

import { passwordSession, sameOrigin } from "@/lib/server/session";

export async function POST(request: NextRequest) {
  if (!sameOrigin(request)) {
    return NextResponse.json({ detail: "Invalid request origin" }, { status: 403 });
  }

  let payload: { name?: unknown; email?: unknown; password?: unknown } | null;
  try {
    payload = await request.json();
  } catch {
    return NextResponse.json({ detail: "Invalid JSON body" }, { status: 400 });
  }
  if (
    typeof payload?.name !== "string" || !payload.name.trim() ||
    typeof payload?.email !== "string" || !payload.email ||
    typeof payload?.password !== "string" || !payload.password
  ) {
    return NextResponse.json({ detail: "Name, email, and password are required" }, { status: 422 });
  }
  return passwordSession("/auth/user/signup", {
    name: payload.name.trim(),
    email: payload.email.trim(),
    password: payload.password
  });
}
