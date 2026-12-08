// language: TypeScript, file: json.ts, target: shared response helper
//
// *JSON.stringify emits keys in insertion order. The contract requires ascending
//  byte order so that every adapter's body is byte-identical, so the
//  serialization is done by a stable rewriter instead of by object literal
//  ordering — a literal is correct until someone moves a field.*

function stable(value: unknown): string {
  if (Array.isArray(value)) {
    return '[' + value.map(stable).join(',') + ']';
  }
  if (value && typeof value === 'object') {
    const record = value as Record<string, unknown>;
    const keys = Object.keys(record).sort();
    return '{' + keys.map((k) => JSON.stringify(k) + ':' + stable(record[k])).join(',') + '}';
  }
  return JSON.stringify(value);
}

export function json(payload: unknown, status = 200): Response {
  return new Response(stable(payload), {
    status,
    headers: { 'Content-Type': 'application/json; charset=utf-8' },
  });
}

export function failed(): Response {
  return json({ error: 'validation_failed' }, 422);
}
