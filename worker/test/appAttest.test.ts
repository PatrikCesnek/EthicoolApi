import assert from "node:assert/strict"
import { test } from "node:test"
import { verifyAssertion, verifyAttestation } from "../src/appAttest.ts"
import { bytes, toBase64 } from "../src/encoding.ts"
import { appleSample } from "./appleSample.ts"
import { FakePhone } from "./fakePhone.ts"

const appId = "TEAM.app"
const now = new Date("2026-12-27T10:00:00Z")
const clientDataHash = new Uint8Array(32).fill(7)
const phone = await FakePhone.make()

test("accepts Apple's own example with Apple's real certificate", async () => {
  const { attestation, keyId, date } = appleSample
  const input = { attestation, keyId, appId: appleSample.appId, clientDataHash: bytes(appleSample.clientDataHash), now: new Date(date) }

  assert.equal((await verifyAttestation(input)).length, 88)
  await assert.rejects(verifyAttestation({ ...input, now }), { status: 401, message: /date/ })
})

test("accepts a proof from the real app", async () => {
  const attestation = await phone.attest(appId, clientDataHash)
  const key = await verifyAttestation({ attestation, keyId: phone.keyId, clientDataHash, appId, now }, phone.rootKey)

  assert.equal(key, toBase64(phone.publicKey))
})

const refuses = (what: string, message: RegExp, make: () => Promise<Partial<Parameters<typeof verifyAttestation>[0]>>) =>
  test(`refuses ${what}`, async () => {
    const input = { attestation: await phone.attest(appId, clientDataHash), keyId: phone.keyId, clientDataHash, appId, now }
    await assert.rejects(verifyAttestation({ ...input, ...await make() }, phone.rootKey), { status: 401, message })
  })

refuses("another app", /app/, async () => ({ attestation: await phone.attest("TEAM.other", clientDataHash) }))
refuses("another challenge", /nonce/, async () => ({ clientDataHash: new Uint8Array(32) }))
refuses("certificates not made by Apple", /chain/, async () =>
  ({ attestation: await phone.attest(appId, clientDataHash, { root: await FakePhone.otherRoot() }) }))
refuses("a certificate that may not sign others", /authority/, async () =>
  ({ attestation: await phone.attest(appId, clientDataHash, { isAuthority: false }) }))
refuses("a development build", /environment/, async () =>
  ({ attestation: await phone.attest(appId, clientDataHash, { environment: "appattestdevelop" }) }))
refuses("a key that was used before", /counter/, async () =>
  ({ attestation: await phone.attest(appId, clientDataHash, { counter: 1 }) }))
refuses("another credential", /credential/, async () =>
  ({ attestation: await phone.attest(appId, clientDataHash, { credential: new Uint8Array(32) }) }))
refuses("the key id of another phone", /key/, async () => ({ keyId: (await FakePhone.make()).keyId }))
refuses("another spelling of the key id without padding", /key/, async () => ({ keyId: phone.keyId.replace(/=+$/, "") }))
refuses("another spelling of the key id with a space", /key/, async () => ({ keyId: ` ${phone.keyId}` }))
refuses("an expired certificate", /date/, async () => ({ now: new Date("2027-01-02T00:00:00Z") }))
refuses("text that is not Base64", /./, async () => ({ attestation: "%%%" }))
refuses("empty data", /./, async () => ({ attestation: "" }))

test("a cut-off or damaged proof never gives another key", async () => {
  const whole = Uint8Array.from(atob(await phone.attest(appId, clientDataHash)), (character) => character.charCodeAt(0))
  const check = (data: Uint8Array) => verifyAttestation(
    { attestation: toBase64(data), keyId: phone.keyId, clientDataHash, appId, now }, phone.rootKey)
  let accepted = 0
  for (let position = 0; position < whole.length; position++) {
    await assert.rejects(check(whole.slice(0, position)), { status: 401 })
    const damaged = whole.slice()
    damaged[position] = (damaged[position] ?? 0) ^ 0xff
    const key = await check(damaged).catch((error: { status: number }) => error.status)
    if (key !== 401) {
      accepted++
      assert.equal(key, toBase64(phone.publicKey))
    }
  }
  // Only packaging that no signature covers, such as the unused receipt.
  assert.ok(accepted < 30)
})

test("a signed request is accepted and tells its number", async () => {
  const assertion = await phone.assert(appId, "request", 5)
  const input = { assertion, publicKey: toBase64(phone.publicKey), clientData: "request", appId }

  assert.equal(await verifyAssertion(input), 5)
  await assert.rejects(verifyAssertion({ ...input, clientData: "changed" }), { status: 401, message: /signature/ })
  await assert.rejects(verifyAssertion({ ...input, appId: "TEAM.other" }), { status: 401, message: /app/ })
  await assert.rejects(verifyAssertion({ ...input, publicKey: toBase64((await FakePhone.make()).publicKey) }), { status: 401 })
  await assert.rejects(verifyAssertion({ ...input, assertion: "" }), { status: 401 })
})
