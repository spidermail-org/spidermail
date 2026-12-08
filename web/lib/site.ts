/**
 * Facts more than one page needs, and the ones that belong to whoever runs the site.
 *
 * SITE_URL comes from the environment at build time (Next inlines NEXT_PUBLIC_*). Unset, it is
 * localhost, which is right for `npm run dev` and wrong for production: Open Graph URLs and the
 * download links would point at localhost, so the Docker build refuses to run without it.
 *
 * SOURCE_URL is the public repository. Until it is set, the site does not claim the code can be
 * read: "open source" with no link is a promise nobody can check.
 */
export const SITE_URL = (process.env.NEXT_PUBLIC_SITE_URL || "http://localhost:3000").replace(/\/$/, "");
export const SITE_NAME = "Spider Mail";
export const SOURCE_URL = process.env.NEXT_PUBLIC_SOURCE_URL || null;
/** Shown on the privacy page when set. Not written into the code: it is somebody's address. */
export const CONTACT_EMAIL = process.env.NEXT_PUBLIC_CONTACT_EMAIL || null;
/** The legal name of whoever sells the app, shown on /terms when set (Paddle asks for it there).
    Not written into the code: it is somebody's name. */
export const LEGAL_NAME = process.env.NEXT_PUBLIC_LEGAL_NAME || null;
/** Days after buying in which a refund is given for any reason. /refund, /terms and /pricing print it. */
export const REFUND_DAYS = 14;

/**
 * Whether the site hands out the app. Off until the build has been tested: the site can be live
 * before the app is. Off, every Download button says "Coming soon", /download says "Not published
 * yet" and no release is shown, whatever public/releases.json lists. Set NEXT_PUBLIC_DOWNLOADS_OPEN=1
 * (a build argument) and rebuild to open it, after copying the disk image to the server.
 */
export const DOWNLOADS_OPEN = process.env.NEXT_PUBLIC_DOWNLOADS_OPEN === "1";

/** The DMGs are served by nginx from this folder, never through Next. */
export const RELEASES_PATH = "/releases/";
