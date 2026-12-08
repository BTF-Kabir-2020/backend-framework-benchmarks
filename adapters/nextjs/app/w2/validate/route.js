import { NextResponse } from "next/server";

export const dynamic = "force-dynamic";

function failed() {
  return NextResponse.json({ error: "validation_failed" }, { status: 422 });
}

export async function POST(request) {
  let payload;

  // `request.json()` throws on a malformed body. Route Handlers have no body
  // parser of their own, so the contract's 422 is produced here rather than by
  // a framework error page.
  try {
    payload = await request.json();
  } catch {
    return failed();
  }

  if (payload === null || typeof payload !== "object" || Array.isArray(payload)) {
    return failed();
  }

  const { id, name, tags } = payload;

  if (!Number.isInteger(id) || id < 1 || id > 1_000_000) {
    return failed();
  }

  // Code-point count, matching PHP's mb_strlen and Go's rune count. A plain
  // `name.length` would be UTF-16 code units and would disagree on astral
  // characters.
  if (typeof name !== "string" || [...name].length < 1 || [...name].length > 64) {
    return failed();
  }

  if (!Array.isArray(tags) || tags.length > 8) {
    return failed();
  }

  let checksum = 0;

  for (const tag of tags) {
    if (typeof tag !== "string") {
      return failed();
    }

    // Byte length, not code units: the contract's checksum is UTF-8 bytes.
    checksum += Buffer.byteLength(tag, "utf8");
  }

  // Key insertion order is the canonical order: checksum, id, name, tagCount.
  return NextResponse.json({ checksum, id, name, tagCount: tags.length });
}
