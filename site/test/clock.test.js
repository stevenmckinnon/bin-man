import { test } from "node:test";
import assert from "node:assert/strict";
import { clock } from "../src/street/clock.js";

const now = new Date(2026, 11, 27, 11, 12);

test("the street keeps the visitor's own time", () => {
  for (const search of ["", "?ref=x", "?hour=", "?hour=24", "?hour=-1", "?hour=noon"]) {
    assert.deepEqual(clock(search, now), { hour: 11, minute: 12 }, search);
  }
});

test("?hour= shows another time of day, midnight included", () => {
  assert.deepEqual(clock("?hour=0", now), { hour: 0, minute: 30 });
  assert.deepEqual(clock("?ref=x&hour=21", now), { hour: 21, minute: 30 });
  assert.deepEqual(clock("?hour=23&ref=x", now), { hour: 23, minute: 30 });
});
