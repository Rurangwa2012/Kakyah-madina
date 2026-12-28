import type { NextConfig } from "next";

// Phase 2: the restaurant moved under /restaurant/*. Old addresses (bookmarks, printed QR
// codes, home-screen shortcuts) keep working through temporary redirects.
const restaurantPages = [
  "dashboard",
  "pos",
  "orders",
  "group-orders",
  "shifts",
  "menu",
  "inventory",
  "purchases",
  "buffet",
  "expenses",
  "reports",
  "reconciliation",
  "settings",
];

function supabaseImageHost(): { protocol: "https"; hostname: string }[] {
  try {
    const url = new URL(process.env.NEXT_PUBLIC_SUPABASE_URL ?? "");
    return url.protocol === "https:" ? [{ protocol: "https", hostname: url.hostname }] : [];
  } catch {
    return [];
  }
}

const nextConfig: NextConfig = {
  reactStrictMode: true,
  // Menu images come from the Supabase project of this deployment (no project is hard-coded).
  images: { remotePatterns: supabaseImageHost() },
  async redirects() {
    return [
      ...restaurantPages.map((page) => ({
        source: `/${page}`,
        destination: `/restaurant/${page}`,
        permanent: false,
      })),
      { source: "/employees", destination: "/admin/employees", permanent: false },
      { source: "/activity", destination: "/admin/activity", permanent: false },
    ];
  },
};

export default nextConfig;
