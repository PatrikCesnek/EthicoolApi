import assert from "node:assert/strict"
import { test } from "node:test"
import catalog from "../../Config/catalog.json" with { type: "json" }
import { Refusal } from "../src/refusal.ts"
import { confirm, list, suggest, type Sender } from "../src/suggestions.ts"
import { testDatabase } from "./database.ts"

const today = new Date("2026-12-27T10:00:00Z")
const phone = (id: string, country: string | undefined = "SK"): Sender => ({ keyId: id, country, secret: "test secret" })
const shop = { place: { id: "node/123" }, values: ["locallyOwned"], link: "https://example.org/about" }

const refuses = (status: number, body: unknown, sender = phone("a")) => {
  const db = testDatabase()
  return assert.rejects(suggest(db, sender, body, today), (error: unknown) => error instanceof Refusal && error.status === status)
    .then(() => assert.deepEqual(db.rows("SELECT * FROM suggestions"), []))
}

test("stores a good value for a place", async () => {
  const db = testDatabase()
  await suggest(db, phone("a"), shop, today)

  assert.deepEqual(await list(db), [{
    id: 1, place: "node/123", name: null, lat: null, lon: null,
    value: "locallyOwned", link: "https://example.org/about", date: "2026-12-27", confirmations: 1
  }])
})

test("stores several values at once", async () => {
  const db = testDatabase()
  await suggest(db, phone("a"), { ...shop, values: ["locallyOwned", "handmade"] }, today)

  assert.deepEqual((await list(db)).map(({ value }) => value), ["locallyOwned", "handmade"])
})

test("stores a typed place by its rounded position", async () => {
  const db = testDatabase()
  await suggest(db, phone("a"), { ...shop, place: { name: "  Dobrý  obchod ", lat: 48.148612, lon: 17.107749 } }, today)
  const [saved] = await list(db)

  assert.equal(saved?.place, "typed/48.1486_17.1077")
  assert.equal(saved?.name, "Dobrý obchod")
})

for (const [reason, change] of Object.entries({
  "an unknown value": { values: ["nonsense"] },
  "criticism": { values: ["fastFashion"] },
  "no value": { values: [] },
  "the same value twice": { values: ["vegan", "vegan"] },
  "too many values": { values: ["vegan", "organic", "handmade", "charity", "secondHand", "fairTrade"] },
  "a missing link": { link: undefined },
  "an insecure link": { link: "http://example.org" },
  "a script as link": { link: "javascript:alert(1)" },
  "a link with a password": { link: "https://user:secret@example.org" },
  "a link to a private address": { link: "https://192.168.0.1/admin" },
  "a link to this computer": { link: "https://localhost/" },
  "a very long link": { link: `https://example.org/${"a".repeat(300)}` },
  "a made-up place number": { place: { id: "shop/5" } },
  "a place number with extra text": { place: { id: "node/5;DROP" } },
  "a name that is too long": { place: { name: "a".repeat(81), lat: 1, lon: 1 } },
  "an empty name": { place: { name: "  ", lat: 1, lon: 1 } },
  "a name with control characters": { place: { name: "a\u0000b", lat: 1, lon: 1 } },
  "a position off the globe": { place: { name: "Shop", lat: 91, lon: 1 } },
  "a position that is not a number": { place: { name: "Shop", lat: "1", lon: 1 } }
})) {
  test(`refuses ${reason}`, () => refuses(400, { ...shop, ...change }))
}

test("refuses something that is not an object", async () => {
  for (const body of [null, 5, "text", [], {}]) await refuses(400, body)
})

test("wheelchair access needs no link", async () => {
  const db = testDatabase()
  await suggest(db, phone("a"), { place: { id: "way/7" }, values: ["wheelchair"] }, today)

  assert.equal((await list(db))[0]?.link, null)
})

const restricted = catalog.values.find(({ id }) => id === "lgbtqWelcoming")?.unavailableIn ?? []
test("knows all restricted countries", () => assert.equal(restricted.length, 81))
for (const country of [...restricted, undefined, "T1", "XX"]) {
  test(`refuses sensitive suggestions sent from ${country}`, async () => {
    for (const value of ["lgbtqWelcoming", "againstDiscrimination"]) {
      await refuses(403, { ...shop, values: [value] }, { ...phone("a"), country })
    }
  })
}

test("accepts LGBTQ+ suggestions elsewhere, but only for places on OpenStreetMap", async () => {
  await suggest(testDatabase(), phone("a", "CZ"), { ...shop, values: ["lgbtqWelcoming"] }, today)
  await refuses(400, { ...shop, values: ["lgbtqWelcoming"], place: { name: "Bar", lat: 1, lon: 1 } })
})

test("the same suggestion from another phone confirms it", async () => {
  const db = testDatabase()
  await suggest(db, phone("a"), shop, today)
  await suggest(db, phone("b"), { ...shop, link: "https://other.example" }, today)
  const saved = await list(db)

  assert.equal(saved.length, 1)
  assert.equal(saved[0]?.confirmations, 2)
  assert.equal(saved[0]?.link, "https://example.org/about")
})

test("one phone counts once", async () => {
  const db = testDatabase()
  await suggest(db, phone("a"), shop, today)
  await suggest(db, phone("a"), shop, today)
  await confirm(db, phone("a"), { suggestionId: 1 }, today)
  await confirm(db, phone("b"), { suggestionId: 1 }, today)
  await confirm(db, phone("b"), { suggestionId: 1 }, today)

  assert.equal((await list(db))[0]?.confirmations, 2)
})

test("confirming something unknown is refused", async () => {
  for (const [body, status] of [[{ suggestionId: 9 }, 404], [{ suggestionId: "1" }, 400], [null, 400]] as const) {
    await assert.rejects(confirm(testDatabase(), phone("a"), body, today), { status })
  }
})

test("LGBTQ+ suggestions cannot be confirmed from a restricted country", async () => {
  const db = testDatabase()
  await suggest(db, phone("a", "CZ"), { ...shop, values: ["lgbtqWelcoming"] }, today)

  await assert.rejects(confirm(db, phone("b", "UG"), { suggestionId: 1 }, today), { status: 403 })
  assert.equal((await list(db))[0]?.confirmations, 1)
})

test("a phone can send ten suggestions a day", async () => {
  const db = testDatabase()
  const send = (number: number, day = today) => suggest(db, phone("a"), { ...shop, place: { id: `node/${number}` } }, day)
  for (let number = 1; number <= 10; number++) await send(number)

  await assert.rejects(send(11), { status: 429 })
  assert.equal((await list(db)).length, 10)
  await suggest(db, phone("b"), { ...shop, place: { id: "node/11" } }, today)
  await send(12, new Date("2026-12-28T00:00:01Z"))
})

test("a phone can confirm fifty times a day", async () => {
  const db = testDatabase()
  await suggest(db, phone("a"), shop, today)
  for (let count = 0; count < 50; count++) await confirm(db, phone("b"), { suggestionId: 1 }, today)

  await assert.rejects(confirm(db, phone("b"), { suggestionId: 1 }, today), { status: 429 })
})

test("nothing saved reveals which phone suggested what", async () => {
  const db = testDatabase()
  await suggest(db, phone("my-phone"), { ...shop, values: ["locallyOwned", "handmade"] }, today)
  const votes = db.rows("SELECT voter FROM votes").map(({ voter }) => voter)
  const saved = JSON.stringify([db.rows("SELECT * FROM votes"), db.rows("SELECT * FROM limits"), db.rows("SELECT * FROM suggestions")])

  assert.equal(new Set(votes).size, 2)
  assert.ok(!saved.includes("my-phone"))
})

test("old daily counts are deleted", async () => {
  const db = testDatabase()
  await suggest(db, phone("a"), shop, new Date("2026-12-20T10:00:00Z"))
  await suggest(db, phone("a"), shop, today)

  assert.deepEqual(db.rows("SELECT day FROM limits"), [{ day: "2026-12-27" }])
})

test("a hundred people at once are all stored", async () => {
  const db = testDatabase()
  await Promise.all(Array.from({ length: 100 }, (_, number) =>
    suggest(db, phone(`phone ${number}`), { ...shop, place: { id: `node/${number + 1}` } }, today)))

  assert.equal((await list(db)).length, 100)
})
