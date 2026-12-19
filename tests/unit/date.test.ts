import { describe, expect, it } from "vitest";
import { addDays, dateKeyStartMs, rangeForFilter, riyadhLocalToMs, startOfWeek, toDateKey } from "@/utils/date";

describe("business dates use Asia/Riyadh (UTC+3)", () => {
  it("puts 22:30 UTC on the next Riyadh day", () => {
    expect(toDateKey(new Date("2026-12-19T22:30:00Z"))).toBe("2026-12-20");
    expect(toDateKey(new Date("2026-12-19T20:59:59Z"))).toBe("2026-12-19");
  });

  it("starts a Riyadh day at 21:00 UTC the evening before", () => {
    expect(new Date(dateKeyStartMs("2026-12-20")).toISOString()).toBe("2026-12-19T21:00:00.000Z");
  });

  it("reads datetime-local input as Riyadh time", () => {
    expect(new Date(riyadhLocalToMs("2026-12-20T13:15")).toISOString()).toBe("2026-12-20T10:15:00.000Z");
  });

  it("adds days across month and year ends", () => {
    expect(addDays("2026-12-31", 1)).toBe("2027-01-01");
    expect(addDays("2027-03-01", -1)).toBe("2027-02-28");
  });

  it("starts weeks on Monday in Riyadh", () => {
    // Sunday 2026-12-20 01:00 Riyadh = Saturday 22:00 UTC
    expect(toDateKey(startOfWeek(new Date("2026-12-19T22:00:00Z")))).toBe("2026-12-14");
  });

  it("custom ranges cover whole Riyadh days", () => {
    const range = rangeForFilter("custom", "2026-12-01", "2026-12-02");
    expect(new Date(range.start).toISOString()).toBe("2026-11-30T21:00:00.000Z");
    expect(new Date(range.end).toISOString()).toBe("2026-12-02T20:59:59.999Z");
  });
});
