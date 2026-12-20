import type { Metadata, Viewport } from "next";
import { AuthProvider } from "@/hooks/useAuth";
import { I18nProvider } from "@/i18n/I18nProvider";
import { AccessProvider } from "@/hooks/useAccess";
import { EnvironmentBanner } from "@/components/EnvironmentBanner";
import "./globals.css";

export const metadata: Metadata = {
  title: "Kak Yah Group ERP",
  description: "Kak Yah Group: restaurant, catering, laundry and finance in one platform",
  applicationName: "Kak Yah Group ERP",
  manifest: "/manifest.json",
  appleWebApp: {
    capable: true,
    title: "Kak Yah",
    statusBarStyle: "default",
  },
  icons: {
    icon: "/icons/icon.svg",
    apple: "/icons/icon.svg",
  },
};

export const viewport: Viewport = {
  themeColor: "#b23a1e",
  width: "device-width",
  initialScale: 1,
  maximumScale: 1,
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en" suppressHydrationWarning>
      <body>
        <I18nProvider>
          <AuthProvider>
            <EnvironmentBanner />
            <AccessProvider>{children}</AccessProvider>
          </AuthProvider>
        </I18nProvider>
      </body>
    </html>
  );
}
