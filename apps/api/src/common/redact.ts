/**
 * Removes sensitive values before anything is logged or stored in audit metadata.
 * Keys are matched case-insensitively; 12-digit runs (Aadhaar-shaped) are masked in any string.
 */
const SENSITIVE_KEYS = /pass(word)?|token|secret|otp|authorization|cookie|aadhaar|idnumber|id_number|pin|signature/i;

export function redact<T>(value: T, depth = 0): T {
  if (depth > 6 || value === null || value === undefined) return value;
  if (typeof value === 'string') return value.replace(/\b\d{4}\s?\d{4}\s?\d{4}\b/g, 'XXXXXXXX####') as unknown as T;
  if (Array.isArray(value)) return value.map((v) => redact(v, depth + 1)) as unknown as T;
  if (typeof value === 'object') {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      out[k] = SENSITIVE_KEYS.test(k) ? '[REDACTED]' : redact(v, depth + 1);
    }
    return out as T;
  }
  return value;
}
