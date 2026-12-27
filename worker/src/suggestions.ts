import { signed } from "./encoding.ts"
import { Refusal } from "./refusal.ts"
import { readSuggestion, record, requireAvailable } from "./rules.ts"

export interface Sender {
  keyId: string
  country: string | undefined
  /** Makes the codes in the database useless for anybody who does not know it. */
  secret: string
}

export interface SavedSuggestion {
  id: number
  place: string
  name: string | null
  lat: number | null
  lon: number | null
  value: string
  link: string | null
  date: string
  confirmations: number
}

const dailyLimits = { suggest: 10, confirm: 50 }

/** Saves one entry per value. Something that was suggested before counts as a confirmation. */
export async function suggest(db: D1Database, sender: Sender, body: unknown, now: Date): Promise<void> {
  const { place, values, link } = readSuggestion(body)
  requireAvailable(values, sender.country)
  await countAction(db, sender, "suggest", now)

  // Bundled, because every separate call to the database costs computing time, which the free plan limits.
  const saved = await db.batch<{ id: number }>(values.flatMap((value) => [
    db.prepare(`INSERT INTO suggestions (place, name, lat, lon, value, link, date) VALUES (?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT DO NOTHING`).bind(place.id, place.name, place.lat, place.lon, value, link, day(now)),
    db.prepare("SELECT id FROM suggestions WHERE place = ? AND value = ?").bind(place.id, value)
  ]))
  await vote(db, sender, saved.flatMap(({ results }) => results.map(({ id }) => id)))
}

export async function confirm(db: D1Database, sender: Sender, body: unknown, now: Date): Promise<void> {
  const { suggestionId } = record(body)
  if (!Number.isSafeInteger(suggestionId)) throw new Refusal(400, "Expected a number")
  await countAction(db, sender, "confirm", now)

  const saved = await db.prepare("SELECT id, value FROM suggestions WHERE id = ?")
    .bind(suggestionId).first<{ id: number, value: string }>()
  if (!saved) throw new Refusal(404, "Unknown suggestion")
  requireAvailable([saved.value], sender.country)
  await vote(db, sender, [saved.id])
}

export async function list(db: D1Database): Promise<SavedSuggestion[]> {
  return (await db.prepare("SELECT * FROM suggestions ORDER BY id").all<SavedSuggestion>()).results
}

async function vote(db: D1Database, sender: Sender, suggestions: number[]): Promise<void> {
  const votes = await Promise.all(suggestions.map(async (suggestion) => {
    const voter = await signed(sender.secret, `vote ${suggestion} ${sender.keyId}`)
    return [
      db.prepare("INSERT INTO votes (suggestion_id, voter) VALUES (?, ?) ON CONFLICT DO NOTHING").bind(suggestion, voter),
      db.prepare("UPDATE suggestions SET confirmations = (SELECT COUNT(*) FROM votes WHERE suggestion_id = ?1) WHERE id = ?1")
        .bind(suggestion)
    ]
  }))
  await db.batch(votes.flat())
}

async function countAction(db: D1Database, sender: Sender, action: keyof typeof dailyLimits, now: Date): Promise<void> {
  const today = day(now)
  const yesterday = day(new Date(now.getTime() - 24 * 60 * 60 * 1000))
  const voter = await signed(sender.secret, `${action} ${today} ${sender.keyId}`)
  const [, counted] = await db.batch<{ count: number }>([
    db.prepare("DELETE FROM limits WHERE day < ?").bind(yesterday),
    db.prepare(`INSERT INTO limits (day, voter, count) VALUES (?, ?, 1)
      ON CONFLICT DO UPDATE SET count = count + 1 RETURNING count`).bind(today, voter)
  ])
  const count = counted?.results[0]?.count
  if (count === undefined || count > dailyLimits[action]) throw new Refusal(429, "Enough for today")
}

const day = (date: Date): string => date.toISOString().slice(0, 10)
