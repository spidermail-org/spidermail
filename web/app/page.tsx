import type { Metadata } from "next";

import Extras from "@/components/Extras";
import Faq from "@/components/Faq";
import Features from "@/components/Features";
import Footer from "@/components/Footer";
import Hero from "@/components/Hero";
import Nav from "@/components/Nav";
import Privacy from "@/components/Privacy";
import Specs from "@/components/Specs";
import { latestRelease } from "@/lib/releases";
import { SITE_NAME, SITE_URL } from "@/lib/site";

export const metadata: Metadata = { alternates: { canonical: "/" } };

export default async function Home() {
  // Read at build time: releases.json ships with the site, so a new release is a new deploy.
  const release = await latestRelease();
  const jsonLd = {
    "@context": "https://schema.org",
    "@type": "SoftwareApplication",
    name: SITE_NAME,
    url: `${SITE_URL}/`,
    downloadUrl: `${SITE_URL}/download`,
    applicationCategory: "CommunicationApplication",
    operatingSystem: "macOS 15 or later",
    offers: { "@type": "Offer", price: "0", priceCurrency: "USD" },
    ...(release ? { softwareVersion: release.version } : {}),
  };
  return (
    <>
      <script type="application/ld+json" dangerouslySetInnerHTML={{ __html: JSON.stringify(jsonLd).replace(/</g, "\\u003c") }} />
      <Nav />
      <main>
        <Hero release={release} />
        <Privacy />
        <Features />
        <Extras />
        <Faq />
        <Specs release={release} />
      </main>
      <Footer />
    </>
  );
}
