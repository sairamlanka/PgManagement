import { currentPeriod, nextPeriod, periodBounds } from '../src/common/period';
import { rentForPeriod } from '../src/invoices/invoices.service';

const d = (s: string) => new Date(`${s}T00:00:00Z`);

describe('rent calculation', () => {
  it('charges the full rent for a whole month', () => {
    expect(rentForPeriod(800000n, '2026-12', d('2026-11-15'), null)).toBe(800000n);
    expect(rentForPeriod(800000n, '2026-12', d('2026-12-01'), null)).toBe(800000n);
  });

  it('prorates the joining month by day, rounded to the rupee', () => {
    // Joins 16 Dec: 16 of 31 days.
    expect(rentForPeriod(800000n, '2026-12', d('2026-12-16'), null)).toBe(412900n);
  });

  it('prorates the check-out month and charges nothing after it', () => {
    // Leaves 10 Feb 2027: 10 of 28 days.
    expect(rentForPeriod(800000n, '2027-02', d('2026-01-01'), d('2027-02-10'))).toBe(285700n);
    expect(rentForPeriod(800000n, '2027-03', d('2026-01-01'), d('2027-02-10'))).toBe(0n);
  });

  it('handles periods in India time', () => {
    // 31 Dec 2026 20:00 UTC is already 1 Jan 2027 in India.
    expect(currentPeriod(new Date('2026-12-31T20:00:00Z'))).toBe('2027-01');
    expect(nextPeriod('2026-12')).toBe('2027-01');
    expect(periodBounds('2028-02').days).toBe(29);
  });
});
