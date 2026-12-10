/** Formats paise with Indian digit grouping: 150000000n -> "₹15,00,000". */
export function formatPaise(paise: bigint, prefix = '₹'): string {
  const rupees = paise / 100n;
  const p = paise % 100n;
  const s = rupees.toString();
  const last3 = s.slice(-3);
  const rest = s.slice(0, -3).replace(/\B(?=(\d{2})+(?!\d))/g, ',');
  return `${prefix}${rest ? `${rest},` : ''}${last3}${p ? `.${String(p).padStart(2, '0')}` : ''}`;
}

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/** "2026-12" -> "Dec 2026" */
export function periodLabel(period: string): string {
  const [y, m] = period.split('-');
  return `${MONTHS[Number(m) - 1]} ${y}`;
}

/** A date-only value as "5 Dec". */
export function shortDate(d: Date): string {
  return `${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]}`;
}
