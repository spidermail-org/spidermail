import type { Metadata, Viewport } from "next";
import "./globals.css";

import { SITE_NAME, SITE_URL } from "@/lib/site";

const title = "Spider Mail - Private Email App for Mac";
const description =
  "A native Mac mail client that connects only to your mail server, encrypts your mail on disk and shows you every connection it makes. Free, for macOS 15 and later.";

export const metadata: Metadata = {
  metadataBase: new URL(SITE_URL),
  title: { default: title, template: `%s - ${SITE_NAME}` },
  description,
  applicationName: SITE_NAME,
  openGraph: { title, description, type: "website", url: SITE_URL, siteName: SITE_NAME },
};

export const viewport: Viewport = {
  themeColor: [
    { media: "(prefers-color-scheme: light)", color: "#ffffff" },
    { media: "(prefers-color-scheme: dark)", color: "#121217" },
  ],
};

/* The one third-party script on this site: Webyz visit counting (no cookies; it honours Do Not
   Track). It is on the website only. The app has no analytics and never contacts this site on its
   own. The footer and /privacy say exactly this: change them together with this tag. */
export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="en" className="h-full antialiased">
      <body className="min-h-full">
        {children}
        <script
          src="https://api.webyz.io/js/script.js"
          data-site-id="f86641c6-ce2c-4722-8c82-64b02155bf68"
          data-endpoint="https://api.webyz.io/api/v1/track"
          data-outbound-links="true"
          data-file-downloads="true"
          data-track-404="true"
          defer
        />
      </body>
    </html>
  );
}
