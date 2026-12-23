// Who may use the admin page: the owners in GLOS_ADMIN_EMAILS, and the admins they added on the page.
import { adminEmails, isAdmin } from "./admin-rules.js";
import { cmd, key, type Db } from "./redis.js";

export type Role = "owner" | "admin" | null;

/** The role of a signed-in email. Only an email that Firebase has verified counts. */
export async function adminRole(db: Db | null, email: string, verified: boolean | undefined): Promise<Role> {
  const e = email.trim().toLowerCase();
  if (isAdmin(e, verified, adminEmails())) return "owner";
  if (!e || !verified || !db) return null;
  return (await cmd(db, ["HGET", key.admins, e])) ? "admin" : null;
}
