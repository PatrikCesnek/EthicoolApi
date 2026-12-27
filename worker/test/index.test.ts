import assert from "node:assert/strict"
import { test } from "node:test"
import { handle, type Env } from "../src/index.ts"
import { bytes } from "../src/encoding.ts"
import { testDatabase } from "./database.ts"
import { FakePhone } from "./fakePhone.ts"

const now = new Date("2026-12-27T10:00:00Z")
const shop = { place: { id: "node/123" }, values: ["locallyOwned"], link: "https://example.org" }

function server() {
  const db = testDatabase()
  const env: Env = { DB: db, APP_ID: "TEAM.app", VOTE_SECRET: "votes", ROBOT_KEY: "robot" }
  const call = async (method: string, path: string, options: { body?: string, headers?: Record<string, string>, at?: Date, root?: string, country?: string } = {}) => {
    const request = new Request(`https://test${path}`, {
      method, headers: options.headers ?? {}, ...(options.body === undefined ? {} : { body: options.body })
    })
    Object.defineProperty(request, "cf", { value: { country: options.country ?? "SK" } })
    return handle(request, env, options.at ?? now, options.root)
  }
  const challenge = async (at = now) => (await (await call("GET", "/v1/challenge", { at })).json() as { challenge: string }).challenge
  const register = async (phone: FakePhone, given?: string, at = now) => {
    const text = given ?? await challenge()
    const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes(text)))
    const attestation = await phone.attest("TEAM.app", hash)
    return call("POST", "/v1/devices", { root: phone.rootKey, at, body: JSON.stringify({ keyId: phone.keyId, attestation, challenge: text }) })
  }
  const headers = async (phone: FakePhone, path: string, body: string, text?: string, counter?: number) => {
    const used = text ?? await challenge()
    return {
      "x-key-id": phone.keyId, "x-challenge": used,
      "x-assertion": await phone.assert("TEAM.app", `POST ${path}\n${used}\n${body}`, counter)
    }
  }
  const send = async (phone: FakePhone, path: string, content: unknown, country?: string) => {
    const body = JSON.stringify(content)
    return call("POST", path, { body, headers: await headers(phone, path, body), ...(country ? { country } : {}) })
  }
  const saved = async () => {
    const response = await call("GET", "/v1/suggestions", { headers: { authorization: "Bearer robot" } })
    return (await response.json() as { suggestions: { confirmations: number }[] }).suggestions
  }
  return { call, challenge, register, headers, send, saved, db }
}

test("a phone registers, suggests, and another one confirms", async () => {
  const { register, send, saved } = server()
  const [first, second] = [await FakePhone.make(), await FakePhone.make()]
  assert.equal((await register(first)).status, 204)
  assert.equal((await register(second)).status, 204)
  assert.equal((await send(first, "/v1/suggestions", shop)).status, 201)
  assert.equal((await send(second, "/v1/confirmations", { suggestionId: 1 })).status, 204)

  assert.deepEqual((await saved()).map(({ confirmations }) => confirmations), [2])
})

test("one phone cannot vote several times by spelling its key differently", async () => {
  const { register, headers, call, saved, db } = server()
  const phone = await FakePhone.make()
  await register(phone)
  const body = JSON.stringify(shop)
  const signedHeaders = await headers(phone, "/v1/suggestions", body)
  await call("POST", "/v1/suggestions", { body, headers: signedHeaders })
  for (const keyId of [phone.keyId.replace(/=+$/, ""), `${phone.keyId.slice(0, 5)} ${phone.keyId.slice(5)}`]) {
    assert.equal((await call("POST", "/v1/suggestions", { body, headers: { ...signedHeaders, "x-key-id": keyId } })).status, 401)
  }

  assert.deepEqual((await saved()).map(({ confirmations }) => confirmations), [1])
  assert.equal(db.rows("SELECT * FROM devices").length, 1)
})

test("registering needs a fresh challenge from this server", async () => {
  const { register, challenge, db } = server()
  const phone = await FakePhone.make()

  assert.equal((await register(phone, "made up")).status, 401)
  assert.equal((await register(phone, await challenge(), new Date(now.getTime() + 6 * 60_000))).status, 401)
  assert.deepEqual(db.rows("SELECT * FROM devices"), [])
})

test("an older request that arrives late is refused", async () => {
  const { register, headers, call } = server()
  const phone = await FakePhone.make()
  await register(phone)
  const body = JSON.stringify(shop)
  const send = async (counter: number) =>
    (await call("POST", "/v1/suggestions", { body, headers: await headers(phone, "/v1/suggestions", body, undefined, counter) })).status

  assert.equal(await send(5), 201)
  assert.equal(await send(4), 401)
})

test("an unregistered phone is refused", async () => {
  const { send, saved } = server()

  assert.equal((await send(await FakePhone.make(), "/v1/suggestions", shop)).status, 401)
  assert.deepEqual(await saved(), [])
})

test("the same request cannot be sent twice", async () => {
  const { register, headers, call, saved } = server()
  const phone = await FakePhone.make()
  await register(phone)
  const body = JSON.stringify(shop)
  const signedHeaders = await headers(phone, "/v1/suggestions", body)

  assert.equal((await call("POST", "/v1/suggestions", { body, headers: signedHeaders })).status, 201)
  assert.equal((await call("POST", "/v1/suggestions", { body, headers: signedHeaders })).status, 401)
  assert.equal((await saved()).length, 1)
})

test("registering again does not make old requests valid", async () => {
  const { register, headers, call } = server()
  const phone = await FakePhone.make()
  await register(phone)
  const body = JSON.stringify(shop)
  const signedHeaders = await headers(phone, "/v1/suggestions", body, undefined, 3)
  await call("POST", "/v1/suggestions", { body, headers: signedHeaders })
  await register(phone)

  assert.equal((await call("POST", "/v1/suggestions", { body, headers: signedHeaders })).status, 401)
})

test("a changed body or address is refused", async () => {
  const { register, headers, call } = server()
  const phone = await FakePhone.make()
  await register(phone)
  const body = JSON.stringify(shop)

  const changed = await headers(phone, "/v1/suggestions", body)
  assert.equal((await call("POST", "/v1/suggestions", { body: body.replace("123", "124"), headers: changed })).status, 401)
  const moved = await headers(phone, "/v1/suggestions", body)
  assert.equal((await call("POST", "/v1/confirmations", { body, headers: moved })).status, 401)
})

test("challenges are only valid for five minutes and cannot be made up", async () => {
  const { register, headers, call, challenge } = server()
  const phone = await FakePhone.make()
  await register(phone)
  const body = JSON.stringify(shop)
  const send = async (text: string, at = now) =>
    (await call("POST", "/v1/suggestions", { body, at, headers: await headers(phone, "/v1/suggestions", body, text) })).status
  const text = await challenge()

  assert.equal(await send(text, new Date(now.getTime() + 6 * 60_000)), 401)
  assert.equal(await send("made up"), 401)
  assert.equal(await send(text.replace(/^\d+/, "9999999999999")), 401)
  assert.equal(await send(text, new Date(now.getTime() + 4 * 60_000)), 201)
})

test("LGBTQ+ suggestions from a restricted country are refused", async () => {
  const { register, send, saved } = server()
  const phone = await FakePhone.make()
  await register(phone)

  assert.equal((await send(phone, "/v1/suggestions", { ...shop, values: ["lgbtqWelcoming"] }, "UG")).status, 403)
  assert.deepEqual(await saved(), [])
})

test("only the robot can read the list", async () => {
  const { call } = server()

  for (const headers of [{}, { authorization: "Bearer wrong" }, { authorization: "robot" }]) {
    assert.equal((await call("GET", "/v1/suggestions", { headers })).status, 401)
  }
})

test("wrong requests get a calm answer", async () => {
  const { call, register, send, headers } = server()
  const phone = await FakePhone.make()
  await register(phone)

  assert.equal((await call("GET", "/")).status, 404)
  assert.equal((await call("DELETE", "/v1/suggestions")).status, 404)
  assert.equal((await call("POST", "/v1/devices", { body: "{" })).status, 400)
  assert.equal((await call("POST", "/v1/devices", { body: "x".repeat(20_001) })).status, 413)
  const broken = "{"
  assert.equal((await call("POST", "/v1/suggestions", { body: broken, headers: await headers(phone, "/v1/suggestions", broken) })).status, 400)
  assert.equal((await send(phone, "/v1/suggestions", { ...shop, values: ["fastFashion"] })).status, 400)
})

test("a hidden problem is not explained to the outside", async () => {
  const { call } = server()
  const response = await handle(new Request("https://test/v1/suggestions", { headers: { authorization: "Bearer robot" } }),
    { DB: {} as D1Database, APP_ID: "", VOTE_SECRET: "", ROBOT_KEY: "robot" }, now)

  assert.equal(response.status, 500)
  assert.equal(await response.text(), '{"error":"Please try again later"}')
  assert.equal((await call("GET", "/v1/challenge")).headers.get("cache-control"), "no-store")
})
