// Email alerts to the admin, through Resend (https://resend.com). Off until RESEND_API_KEY and GLOS_MAIL_FROM are set,
// which needs a domain you own. The alert says only that a message is waiting: no name, address or text leaves the server.
import { adminEmails } from "./admin-rules.js";

export const mailReady = (env: Record<string, string | undefined> = process.env): boolean =>
  !!env.RESEND_API_KEY && !!env.GLOS_MAIL_FROM && adminEmails(env).length > 0;

/** Tells the admins that someone is waiting for an answer. Never throws: the message itself is already saved. */
export async function alertAdmins(site: string): Promise<boolean> {
  if (!mailReady()) return false;
  try {
    const r = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: { authorization: `Bearer ${process.env.RESEND_API_KEY}`, "content-type": "application/json" },
      body: JSON.stringify({
        from: process.env.GLOS_MAIL_FROM,
        to: adminEmails(),
        subject: "New message in Glosay admin",
        text: `Someone wrote to you from their Glosay account page.\n\nRead and answer: ${site}/admin.html#messages\n`,
      }),
      signal: AbortSignal.timeout(4000),
    });
    if (!r.ok) console.error(`admin alert not sent: ${r.status}`);
    return r.ok;
  } catch {
    console.error("admin alert not sent: no answer");
    return false;
  }
}
