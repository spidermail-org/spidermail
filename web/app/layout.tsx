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

/* No analytics and no third-party script, deliberately: a privacy mail client whose site counts
   its visitors would be arguing against itself. Keep it that way. */
export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="en" className="h-full antialiased">
      <body className="min-h-full">{children}</body>
    </html>
  );
}
