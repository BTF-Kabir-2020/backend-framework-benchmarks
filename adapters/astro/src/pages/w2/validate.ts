// language: TypeScript, file: validate.ts, target: Astro endpoint
//
// *Reading the raw body and parsing it here is deliberate: Astro would otherwise
//  let a parse failure become a framework error response, and the contract
//  requires 422 with a fixed body.*
import type { APIRoute } from 'astro';
import { json, failed } from '../../lib/json';

export const prerender = false;

export const POST: APIRoute = async ({ request }) => {
  let payload: unknown;
  try {
    payload = JSON.parse(await request.text());
  } catch {
    return failed();
  }

  if (payload === null || typeof payload !== 'object' || Array.isArray(payload)) {
    return failed();
  }

  const body = payload as Record<string, unknown>;

  const id = body.id;
  if (typeof id !== 'number' || !Number.isInteger(id) || id < 1 || id > 1_000_000) {
    return failed();
  }

  const name = body.name;
  if (typeof name !== 'string' || name.length < 1 || name.length > 64) {
    return failed();
  }

  const tags = body.tags;
  if (!Array.isArray(tags) || tags.length > 8) {
    return failed();
  }

  let checksum = 0;
  for (const tag of tags) {
    if (typeof tag !== 'string') {
      return failed();
    }
    // TextEncoder counts UTF-8 bytes; tag.length would count UTF-16 units and
    // disagree with every other adapter on emoji and astral characters.
    checksum += new TextEncoder().encode(tag).length;
  }

  return json({ checksum, id, name, tagCount: tags.length });
};
