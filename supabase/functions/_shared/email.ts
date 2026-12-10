// Transactional email through Brevo's free plan (300 emails a day). Secrets: BREVO_API_KEY, MAIL_FROM_EMAIL,
// MAIL_FROM_NAME. Without a key, emails are skipped (push and the in-app inbox still work).
export async function sendEmail(to: string, subject: string, text: string): Promise<boolean> {
  const key = Deno.env.get('BREVO_API_KEY');
  const from = Deno.env.get('MAIL_FROM_EMAIL');
  if (!key || !from) return false;
  const res = await fetch('https://api.brevo.com/v3/smtp/email', {
    method: 'POST',
    headers: { 'api-key': key, 'Content-Type': 'application/json', accept: 'application/json' },
    body: JSON.stringify({
      sender: { email: from, name: Deno.env.get('MAIL_FROM_NAME') ?? 'PG Manager' },
      to: [{ email: to }],
      subject,
      textContent: `${text}\n\nOpen the PG Manager app for details.`,
    }),
  });
  if (!res.ok) console.warn('email send failed', res.status);
  return res.ok;
}
