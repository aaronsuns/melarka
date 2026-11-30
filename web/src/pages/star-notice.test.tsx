import { screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach } from "vitest";
import HomePage from "./HomePage";
import { renderWithApp } from "../test/render";
import type { Track } from "../api/types";

const track = { id: 1, title: "歌1", artist: "邓丽君", album: "精选", album_id: 3, duration_ms: 1000, codec: "mp3", bitrate: 320, lossless: false, status: "kept" } as Track;
const routes = { "GET /api/v1/tracks": () => ({ body: { items: [track], next_cursor: "" } }), "GET /api/v1/admin/update-check": () => ({ body: { enabled: false, newer: false } }) };
const DAY = 24 * 3600 * 1000;
const link = () => screen.queryByRole("link", { name: "去 GitHub 点星" });

beforeEach(() => localStorage.clear());
afterEach(() => localStorage.clear());

test("the star card is hidden on the first visit and remembers when it was first due", async () => {
  renderWithApp(<HomePage />, { role: "admin", routes });
  await screen.findByText("歌1");
  expect(link()).toBeNull();
  expect(Number(localStorage.getItem("lark.firstSeen"))).toBeGreaterThan(0);
});

test("the star card shows after a week to an admin and goes away for good when dismissed", async () => {
  localStorage.setItem("lark.firstSeen", String(Date.now() - 8 * DAY));
  renderWithApp(<HomePage />, { role: "admin", routes });
  expect(await screen.findByRole("link", { name: "去 GitHub 点星" })).toHaveAttribute("href", "https://github.com/aaronsuns/melarka");
  await userEvent.click(screen.getByRole("button", { name: "不用了" }));
  expect(link()).toBeNull();
  expect(localStorage.getItem("lark.starDismissed")).toBe("1");
});

test("the star card does not show before a week", async () => {
  localStorage.setItem("lark.firstSeen", String(Date.now() - 2 * DAY));
  renderWithApp(<HomePage />, { role: "admin", routes });
  await screen.findByText("歌1");
  expect(link()).toBeNull();
});

test("members never see the star card", async () => {
  localStorage.setItem("lark.firstSeen", String(Date.now() - 30 * DAY));
  renderWithApp(<HomePage />, { role: "member", routes });
  await screen.findByText("歌1");
  expect(link()).toBeNull();
});
