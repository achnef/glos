import { linkTarget } from "./shared-audio.js";

/**
 * Size and type of the file behind a shared link, from its headers only (nothing is downloaded), so the length
 * of the recording can be estimated before it is transcribed. Null when the server doesn't say.
 * Redirects are followed by hand, and each hop is checked like the link itself (public https, no platforms).
 */
export async function probeLink(url: string): Promise<{ bytes: number; type: string } | null> {
  let current = url;
  for (let hop = 0; hop < 5; hop++) {
    for (const method of ["HEAD", "GET"] as const) {
      let r: Response;
      try {
        r = await fetch(current, {
          method,
          redirect: "manual",
          // GET only asks for the first byte; the total comes back in Content-Range.
          headers: method === "GET" ? { range: "bytes=0-0" } : {},
          signal: AbortSignal.timeout(5000),
        });
      } catch {
        return null;
      }
      if (r.status >= 300 && r.status < 400) {
        const next = r.headers.get("location");
        await r.body?.cancel().catch(() => undefined);
        if (!next) return null;
        const target = linkTarget(new URL(next, current).toString());
        if ("error" in target) return null;
        current = target.url;
        break; // next hop
      }
      const type = r.headers.get("content-type") ?? "";
      const total = Number(/\/(\d+)\s*$/.exec(r.headers.get("content-range") ?? "")?.[1] ?? NaN);
      const length = Number(r.headers.get("content-length") ?? NaN);
      await r.body?.cancel().catch(() => undefined);
      if (method === "HEAD" && (!r.ok || !(length > 0))) continue; // some servers only answer GET
      if (!r.ok) return null;
      const bytes = total > 0 ? total : r.status === 200 && length > 0 ? length : NaN;
      return bytes > 0 ? { bytes, type } : null;
    }
  }
  return null;
}
