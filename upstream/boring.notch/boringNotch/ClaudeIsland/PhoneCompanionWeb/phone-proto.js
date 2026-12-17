/* kxisland phone second screen: pairing and encryption, the same steps as
   PhoneCompanionProtocol.swift (see the comment there). Needs phone-noble.js. */
(function () {
  'use strict';
  const N = window.KXNoble;
  const enc = new TextEncoder();
  const dec = new TextDecoder();

  function concat(...parts) {
    const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
    let o = 0;
    for (const p of parts) { out.set(p, o); o += p.length; }
    return out;
  }

  function b64urlEncode(bytes) {
    let s = '';
    for (const b of bytes) s += String.fromCharCode(b);
    return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  }

  function b64urlDecode(text) {
    if (!/^[A-Za-z0-9_-]*$/.test(text)) return null;
    let s = text.replace(/-/g, '+').replace(/_/g, '/');
    while (s.length % 4) s += '=';
    try {
      const bin = atob(s);
      return Uint8Array.from(bin, (c) => c.charCodeAt(0));
    } catch (e) { return null; }
  }

  const B32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  /* Typed pairing code: case, spaces and dashes ignored; 0/1/8 read as O/I/B. */
  function base32Decode(text) {
    const out = [];
    let buffer = 0, bits = 0;
    for (let ch of text.toUpperCase()) {
      if (ch === ' ' || ch === '-') continue;
      if (ch === '0') ch = 'O'; else if (ch === '1') ch = 'I'; else if (ch === '8') ch = 'B';
      const i = B32.indexOf(ch);
      if (i < 0) return null;
      buffer = ((buffer << 5) | i) & 0xffff;
      bits += 5;
      if (bits >= 8) { out.push((buffer >> (bits - 8)) & 0xff); bits -= 8; }
    }
    return Uint8Array.from(out);
  }

  const hkdf = (ikm, salt, info, len) => N.hkdf(N.sha256, ikm, salt, enc.encode(info), len);
  const hmac = (key, msg) => N.hmac(N.sha256, key, msg);

  function deviceKey(pairingSecret, deviceID) {
    return hkdf(pairingSecret, new Uint8Array(0), 'kxisland-phone-device-v1|' + deviceID, 32);
  }
  function clientProof(key, nc, ns) { return hmac(key, concat(enc.encode('c'), nc, ns)); }
  function serverProof(key, nc, ns) { return hmac(key, concat(enc.encode('s'), nc, ns)); }
  function sessionKeys(key, nc, ns) {
    const salt = concat(nc, ns);
    return { c2s: hkdf(key, salt, 'kxisland-phone-c2s-v1', 32), s2c: hkdf(key, salt, 'kxisland-phone-s2c-v1', 32) };
  }
  function checkCode(key, nc, ns) {
    const b = hkdf(key, concat(nc, ns), 'kxisland-phone-check-v1', 4);
    const v = ((b[0] << 24) >>> 0) + (b[1] << 16) + (b[2] << 8) + b[3];
    return String(v % 10000).padStart(4, '0');
  }
  function equal(a, b) {
    if (a.length !== b.length) return false;
    let d = 0;
    for (let i = 0; i < a.length; i++) d |= a[i] ^ b[i];
    return d === 0;
  }

  function nonce(counter) {
    const n = new Uint8Array(12);
    let c = counter;
    for (let i = 11; i >= 4; i--) { n[i] = c % 256; c = Math.floor(c / 256); }
    return n;
  }

  /* One direction; the counter is never sent, so replayed or reordered
     messages fail to open. */
  class Cipher {
    constructor(key) { this.key = key; this.counter = 0; }
    seal(plaintext) { const out = N.chacha20poly1305(this.key, nonce(this.counter)).encrypt(plaintext); this.counter++; return out; }
    open(message) { const out = N.chacha20poly1305(this.key, nonce(this.counter)).decrypt(message); this.counter++; return out; }
  }

  window.KXProto = {
    concat, b64urlEncode, b64urlDecode, base32Decode, deviceKey, clientProof, serverProof,
    sessionKeys, checkCode, equal, nonce, Cipher, randomBytes: N.randomBytes, enc, dec,
  };
})();
