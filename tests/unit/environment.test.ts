import { afterEach, describe, expect, it, vi } from "vitest";
import { buildEnvironment, environmentBanner, environmentBlock } from "@/lib/environment";
import { businessName } from "@/utils/businessName";

describe("environment indicator", () => {
  afterEach(() => vi.unstubAllEnvs());

  it("uses the explicit build setting", () => {
    vi.stubEnv("NEXT_PUBLIC_APP_ENV", "staging");
    expect(buildEnvironment()).toBe("staging");
  });

  it("treats an unmarked build as production unless it talks to a local Supabase", () => {
    vi.stubEnv("NEXT_PUBLIC_APP_ENV", "");
    vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "https://example.supabase.co");
    expect(buildEnvironment()).toBe("production");
    vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "http://127.0.0.1:54321");
    expect(buildEnvironment()).toBe("local");
  });

  it("shows nothing in production, a strip elsewhere, and a warning when build and database disagree", () => {
    expect(environmentBanner("production", null)).toBeNull();
    expect(environmentBanner("production", "production")).toBeNull();
    expect(environmentBanner("staging", null)).toBe("staging");
    expect(environmentBanner("local", "local")).toBe("local");
    expect(environmentBanner("staging", "production")).toBe("mismatch");
    expect(environmentBanner("production", "staging")).toBe("mismatch");
  });
});

describe("production data block", () => {
  it("blocks local and staging builds on a database marked production", () => {
    expect(environmentBlock("staging", "production")).toBe("production_data");
    expect(environmentBlock("local", "production")).toBe("production_data");
    expect(environmentBlock("production", "production")).toBeNull();
    expect(environmentBlock("staging", "staging")).toBeNull();
    expect(environmentBlock("production", null)).toBeNull();
  });
  it("blocks the production build on a staging or local database", () => {
    expect(environmentBlock("production", "staging")).toBe("test_data");
    expect(environmentBlock("production", "local")).toBe("test_data");
    expect(environmentBlock("staging", null)).toBeNull();
  });
});

describe("translated business names", () => {
  const business = { name: "Kak Yah Laundry", name_ar: "مغسلة", name_ms: "" };
  it("uses the configured translation and falls back to the registered name", () => {
    expect(businessName(business, "ar")).toBe("مغسلة");
    expect(businessName(business, "ms")).toBe("Kak Yah Laundry");
    expect(businessName(business, "en")).toBe("Kak Yah Laundry");
    expect(businessName(null, "en")).toBe("");
  });
});
