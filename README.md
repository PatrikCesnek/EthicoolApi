# EthicoolApi

Free, open data for [Ethicool](https://github.com/PatrikCesnek/EthicoolApp), an app that helps people make conscious choices.

A robot on GitHub collects good places from [OpenStreetMap](https://www.openstreetmap.org) every day, gives them 0 to 5 stars and publishes small JSON files. There is no server and no cost.

## Files

| File | Content |
|---|---|
| `v1/catalog.json` | Values, points, wording and tips in English, German, Czech and Slovak |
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

Every place starts at 2.5. Each fact adds or removes the points listed in `Config/catalog.json`. One area (workers, animals, environment, charity) can add or remove at most 1.5. The result stays between 0 and 5.

The fast fashion note describes a business model, not a specific event. The brands and their sources are in `Config/fast-fashion.json`.

## Something is wrong?

- **A place is wrong or missing:** correct it on [OpenStreetMap](https://www.openstreetmap.org). It appears here within about a week.
- **A brand, a text or a score is wrong:** open an issue with a link to a public source.

## Development

Needs Swift 6. There are no dependencies.

```bash
swift test
swift run ethicool-robot refresh --only fairTrade --data work/data
swift run ethicool-robot publish --data work/data --output work/site
```

- **Branches:** `main` <- `develop` <- `feature/*`. The robot saves its downloads on the separate `data` branch.
- **Refresh:** once a day, the category with the oldest data. Run the Refresh workflow by hand with `all` to refresh everything.
- **Big drops:** a download with over 20% fewer places is refused. If the drop is real, delete that category's `.tsv` file on the `data` branch.
- **Old data:** the Refresh workflow fails when a category is older than 21 days.

## Licence

The place data is available under the Open Database License, see [LICENSE-DATA.md](LICENSE-DATA.md).
