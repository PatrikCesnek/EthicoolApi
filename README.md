# EthicoolApi

Free, open data for [Ethicool](https://github.com/PatrikCesnek/EthicoolApp), an app that helps people make conscious choices.

A robot on GitHub collects good places from [OpenStreetMap](https://www.openstreetmap.org) every day, gives them 0 to 5 stars and publishes small JSON files. There is no server and no cost.

## Files

| File | Content |
|---|---|
| `v1/catalog.json` | Values, wording and tips in English, German, Czech and Slovak |
| `v1/places/<lat>_<lon>.json` | Places in one square of 1 x 1 degree, named after its south-west corner |

A missing square means there are no known places. Example, `v1/places/52_4.json`:

```json
{
  "attribution": "© OpenStreetMap contributors, ODbL 1.0",
  "places": [{
    "id": "node/1",
    "name": "Green Farm",
    "lat": 52.30001, "lon": 4.90001,
    "category": "organic",
    "score": 4,
    "facts": [
      { "value": "organic", "source": "https://www.openstreetmap.org/node/1", "date": "2026-12-25" },
      { "value": "localFood", "source": "https://www.openstreetmap.org/node/1", "date": "2026-12-25" }
    ]
  }]
}
```

`value` refers to an entry in the catalog. `date` is the day we last saw the information.

## Stars

The stars say whether we know something good or a problem. They do not count how many facts we happen to have. There are six areas: workers, animals, environment, charity, inclusion and community. Wheelchair access is a practical fact and never changes the stars.

| What we know | Stars |
|---|---|
| Nothing | 2.5, shown as "not checked yet" |
| Something good in one area, no known problem | 4 |
| Good in two areas | 4.5 |
| Good in three or more areas | 5 |
| Good things and a known problem | 3 |
| Only a known problem | 2 |

A high score means that we know no problem. It does not prove that there is none.

Some values list countries in `unavailableIn`, because the value is against the law there or showing it could put people in danger. No such places are published in those countries. When in doubt a country is on the list: people there can tell us that it is safe, but a mistake could get someone arrested. The list combines [76 Crimes](https://76crimes.com/76-countries-where-homosexuality-is-illegal/) and Our World in Data ([acts](https://ourworldindata.org/grapher/same-sex-sexual-acts-legal), [information](https://ourworldindata.org/grapher/public-morality-laws-on-non-traditional-sexual-relations)), checked in December 2026. Check it at least once a year. When the map server does not recognise one of them, the whole download is refused.

The fast fashion note describes a business model, not a specific event. The brands and their sources are in `Config/fast-fashion.json`.

Many charity shops are only marked as second hand on OpenStreetMap. Second hand shops with a name listed in `Config/charities.json` count as charity shops too.

## Something is wrong?

- **A place is wrong or missing:** correct it on [OpenStreetMap](https://www.openstreetmap.org). It appears here within about a week.
- **A brand, a text or a score is wrong:** open an issue with a link to a public source.

## Suggestions from people

The app sends suggestions to a small Cloudflare Worker (`worker/`), which accepts only requests signed by the real app. Once a day the robot collects them, looks each place up on OpenStreetMap and opens an issue in a **private** review repository.

- Most values are published after three confirmations or with the label `approved`.
- `needsApproval` values and places typed by hand are published only with the label `approved`.
- The label `rejected` hides a suggestion at the next refresh. It always wins and counts for the place and value, whatever link is tried next.
- Links are published in full only after `approved`. Otherwise only the website's address is shown.
- The list is on the branch `community`, which has only one commit, so removed entries do not stay in its history.
- When collecting fails, everything that needs approval is taken offline until it works again, and GitHub sends an email.
- Nothing says who suggested what. The votes in the database are one-way codes.

Settings of this repository: variables `SUGGESTIONS_URL` and `REVIEW_REPOSITORY`, secrets `ROBOT_KEY` and `REVIEW_TOKEN` (issues of the review repository only). Without them this step is skipped.

**Cost:** the Cloudflare account has no payment method and stays on the free plan. At a limit it answers with errors until the next day.

## Development

Needs Swift 6. There are no dependencies.

```bash
swift test
swift run ethicool-robot refresh --only fairTrade --data work/data
swift run ethicool-robot publish --data work/data --community work/community --output work/site
```

```bash
cd worker && npm ci && npm run check && npm test   # needs Node 24
```

- **Branches:** `main` <- `develop` <- `feature/*`. The robot saves its downloads on the separate `data` branch.
- **Refresh:** once a day, the category with the oldest data. Run the Refresh workflow by hand with `all` to refresh everything.
- **Big drops:** a download with over 20% fewer places is refused. If the drop is real, delete that category's `.tsv` file on the `data` branch.
- **Old data:** the Refresh workflow fails when a category is older than 21 days.

## Licence

The place data is available under the Open Database License, see [LICENSE-DATA.md](LICENSE-DATA.md).
