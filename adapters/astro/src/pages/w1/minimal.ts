// language: TypeScript, file: minimal.ts, target: Astro endpoint
import type { APIRoute } from 'astro';
import { json } from '../../lib/json';

export const prerender = false;

export const GET: APIRoute = () => json({ ok: true });
