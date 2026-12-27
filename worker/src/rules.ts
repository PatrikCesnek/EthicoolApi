import catalog from "../../Config/catalog.json" with { type: "json" }
import { Refusal } from "./refusal.ts"

export interface Place {
  /** An OpenStreetMap number such as `node/123`, or `typed/<lat>_<lon>` for a place that is missing there. */
  id: string
  name: string | null
  lat: number | null
  lon: number | null
}

export interface Suggestion {
  place: Place
  values: string[]
  link: string | null
}

type Value = { id: string, area?: string, isProblem: boolean, unavailableIn?: string[] }

const values = new Map((catalog.values as Value[]).map((value) => [value.id, value]))
const maximumValues = 5
const maximumLinkLength = 300
const maximumNameLength = 80

const refuse = (message: string): never => { throw new Refusal(400, message) }

export function record(input: unknown): Record<string, unknown> {
  return typeof input === "object" && input !== null && !Array.isArray(input)
    ? input as Record<string, unknown>
    : refuse("Expected an object")
}

/** Checks everything a phone sends, because anybody can write a program that sends something else. */
export function readSuggestion(input: unknown): Suggestion {
  const body = record(input)
  const place = readPlace(body.place)
  const chosen = readValues(body.values)
  if (place.name !== null && chosen.some((id) => values.get(id)?.unavailableIn)) {
    refuse("This value needs a place that exists on OpenStreetMap")
  }
  // Practical facts have no area. Everyone at the place can see them, so they need no link.
  const needsLink = chosen.some((id) => values.get(id)?.area !== undefined)
  return { place, values: chosen, link: body.link === undefined && !needsLink ? null : readLink(body.link) }
}

/** An unknown country counts as restricted: being wrong could put somebody in danger. */
export function requireAvailable(chosen: string[], country: string | undefined): void {
  for (const id of chosen) {
    const restricted = values.get(id)?.unavailableIn
    if (restricted && (!country || ["T1", "XX"].includes(country) || restricted.includes(country))) {
      throw new Refusal(403, "Not available in this country")
    }
  }
}

function readValues(input: unknown): string[] {
  if (!Array.isArray(input) || input.length === 0 || input.length > maximumValues) return refuse("Expected 1 to 5 values")
  if (new Set(input).size !== input.length) refuse("Every value only once")
  return input.map((id: unknown) => {
    const value = typeof id === "string" ? values.get(id) : undefined
    return value && !value.isProblem ? value.id : refuse("Unknown value")
  })
}

function readPlace(input: unknown): Place {
  const { id, name, lat, lon } = record(input)
  if (id !== undefined) {
    return typeof id === "string" && /^(node|way|relation)\/[1-9]\d{0,15}$/.test(id)
      ? { id, name: null, lat: null, lon: null }
      : refuse("Unknown place number")
  }
  if (typeof lat !== "number" || typeof lon !== "number" || !(Math.abs(lat) <= 90) || !(Math.abs(lon) <= 180)) {
    return refuse("Unknown position")
  }
  if (typeof name !== "string" || /\p{C}/u.test(name)) return refuse("Unreadable name")
  const trimmed = name.trim().replace(/\s+/g, " ")
  if (trimmed.length === 0 || trimmed.length > maximumNameLength) refuse("Name is empty or too long")
  // About 10 metres, so two phones in the same shop mean the same place.
  return { id: `typed/${lat.toFixed(4)}_${lon.toFixed(4)}`, name: trimmed, lat, lon }
}

function readLink(input: unknown): string {
  if (typeof input !== "string" || input.length > maximumLinkLength || !URL.canParse(input)) return refuse("Unreadable link")
  const url = new URL(input)
  const isPublicName = /^([a-z0-9-]+\.)+[a-z][a-z0-9-]+$/.test(url.hostname)
  if (url.protocol !== "https:" || url.username || url.password || url.port || !isPublicName) refuse("Expected a public https link")
  return url.href
}
