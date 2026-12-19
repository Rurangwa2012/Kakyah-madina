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

const nextConfig: NextConfig = {
  reactStrictMode: true,
  images: {
    remotePatterns: [
      {
        protocol: "https",
        hostname: "dspwrfcjdcowuymjazze.supabase.co",
      },
    ],
  },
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
