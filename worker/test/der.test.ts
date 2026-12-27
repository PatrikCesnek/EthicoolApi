import assert from "node:assert/strict"
import { test } from "node:test"
import { elements } from "../src/der.ts"

for (const length of [0, 1, 127, 128, 129, 255, 256, 1000]) {
  test(`reads an element of ${length} bytes`, () => {
    const size = length < 0x80 ? [length] : length < 0x100 ? [0x81, length] : [0x82, length >> 8, length & 0xff]
    const [element, ...rest] = elements(new Uint8Array([0x04, ...size, ...new Uint8Array(length)]))

    assert.equal(element?.content.length, length)
    assert.equal(rest.length, 0)
  })
}

for (const broken of [[0x04], [0x04, 2, 1], [0x04, 0x80, 0], [0x04, 0x83, 0, 0, 1, 1], [0x04, 0x81]]) {
  test(`refuses the broken element ${broken}`, () => assert.throws(() => elements(new Uint8Array(broken))))
}
