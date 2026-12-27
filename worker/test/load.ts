/**
 * Load test: 100 phones suggest 100 places with five values each, the most work possible, at the same moment.
 * 1. node test/load.ts prepare > phones.sql   (keys go to phones.json)
 * 2. npx wrangler d1 execute ethicool-suggestions --local --file phones.sql
 * 3. node test/load.ts <address> <robot key>
 * Only for the local or a separate test database, never for the real one.
 */
import { readFileSync, writeFileSync } from "node:fs"
import { toBase64 } from "../src/encoding.ts"
import { FakePhone } from "./fakePhone.ts"

const appId = "68223M5AWX.com.patrikCesnek.Ethicool"
const count = 100
const [address = "", robotKey = ""] = process.argv.slice(2)

if (address === "prepare") {
  const phones = await Promise.all(Array.from({ length: count }, () => FakePhone.make()))
  writeFileSync("phones.json", JSON.stringify(await Promise.all(phones.map((phone) => phone.save()))))
  for (const { keyId, publicKey } of phones) {
    console.log(`INSERT INTO devices VALUES ('${keyId}', '${toBase64(publicKey)}', 0);`)
  }
} else {
  const phones = await Promise.all((JSON.parse(readFileSync("phones.json", "utf8")) as string[]).map(FakePhone.load))
  const read = async () => ((await (await fetch(`${address}/v1/suggestions`, { headers: { authorization: `Bearer ${robotKey}` } }))
    .json()) as { suggestions: { place: string }[] }).suggestions
  const offset = Date.now() % 1_000_000_000
  const start = performance.now()
  const times = await Promise.all(phones.map(async (phone, index) => {
    const begin = performance.now()
    const { challenge } = await (await fetch(`${address}/v1/challenge`)).json() as { challenge: string }
    const body = JSON.stringify({ place: { id: `node/${offset + index + 1}` }, values: ["locallyOwned", "handmade", "organic", "fairTrade", "vegan"], link: "https://example.org" })
    const response = await fetch(`${address}/v1/suggestions`, {
      method: "POST", body,
      headers: {
        "x-key-id": phone.keyId, "x-challenge": challenge,
        "x-assertion": await phone.assert(appId, `POST /v1/suggestions\n${challenge}\n${body}`, Math.floor(Date.now() / 1000))
      }
    })
    if (response.status !== 201) console.log(response.status, (await response.text()).slice(0, 200))
    return { status: response.status, time: performance.now() - begin }
  }))
  const total = performance.now() - start
  const places = new Set((await read()).map(({ place }) => place))
  const stored = phones.filter((_, index) => places.has(`node/${offset + index + 1}`)).length
  console.log(`accepted ${times.filter(({ status }) => status === 201).length}, stored ${stored} of ${count}`)
  console.log(`all done after ${Math.round(total)} ms, slowest phone ${Math.round(Math.max(...times.map(({ time }) => time)))} ms`)
}
