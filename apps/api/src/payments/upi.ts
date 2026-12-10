/**
 * Builds a UPI deep link (NPCI "upi://pay" format) that opens the tenant's UPI app with the owner's UPI ID,
 * amount and reference filled in. Money moves bank-to-bank; no gateway is involved.
 */
export function buildUpiUrl(opts: { vpa: string; payeeName: string; amountPaise: bigint; reference: string; note: string }): string {
  const rupees = `${opts.amountPaise / 100n}.${String(opts.amountPaise % 100n).padStart(2, '0')}`;
  const params = new URLSearchParams({
    pa: opts.vpa,
    pn: opts.payeeName.slice(0, 50),
    am: rupees,
    cu: 'INR',
    tn: opts.note.slice(0, 50),
    tr: opts.reference,
  });
  // UPI apps expect %20 rather than + for spaces.
  return `upi://pay?${params.toString().replace(/\+/g, '%20')}`;
}

/** "Ravi Kumar" -> "Ravi K." : the minimum needed to recognise a roommate. */
export function shortName(fullName: string): string {
  const parts = fullName.trim().split(/\s+/);
  return parts.length > 1 ? `${parts[0]} ${parts[parts.length - 1][0].toUpperCase()}.` : parts[0];
}
