import { NextResponse } from "next/server";

// Route Handlers are cached only when they can be statically evaluated; the
// explicit opt-out removes any doubt and keeps every request a real request.
export const dynamic = "force-dynamic";

export async function GET() {
  return NextResponse.json({ status: "ok" });
}
