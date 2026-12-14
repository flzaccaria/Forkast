#!/usr/bin/env node
// Makes the key pair the PowerSync keep-alive signs its own token with
// (scripts/powersync_keepalive.mjs, since 14/12/2026 — CAPTCHA, P1.3).
//
//   node scripts/powersync_keepalive_keygen.mjs
//
// Prints two things, and writes nothing to disk:
//   1. the PUBLIC JWKS → PowerSync dashboard → the instance → Client Auth →
//      JWKS (inline), next to "Use Supabase Auth", which stays on;
//   2. the PRIVATE JWK → GitHub secret POWERSYNC_KEEPALIVE_JWK, and nowhere
//      else (not a file, not a chat, not the repo).
// Runbook: docs/powersync_keepalive.md, "Set up or rotate the signing key".
//
// Zero dependencies (Node >= 20).

import { generateKeyPairSync } from 'node:crypto';

const day = new Date().toISOString().slice(0, 10).replaceAll('-', '');
const kid = `forkast-keepalive-${day}`;
const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'P-256' });

const publicJwk = { ...publicKey.export({ format: 'jwk' }), kid, alg: 'ES256', use: 'sig' };
const privateJwk = { ...privateKey.export({ format: 'jwk' }), kid, alg: 'ES256' };

console.log('1) PUBLIC JWKS — paste into PowerSync → Client Auth → JWKS (inline):\n');
console.log(JSON.stringify({ keys: [publicJwk] }, null, 2));
console.log('\n2) PRIVATE JWK — paste into the GitHub secret POWERSYNC_KEEPALIVE_JWK, then clear this terminal:\n');
console.log(JSON.stringify(privateJwk));
