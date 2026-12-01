# Folder file format

The app exports the personal folder as a JSON file and imports such a file back. This
document describes the file, so that a person or another program can read and write it.

## The file

The file is a JSON object, encoded as UTF-8. Its name is `vertep-folder-YYYY-MM-DD.json`,
with the date of the export as a calendar date on the exporting device.

```json
{
  "format": "vertep.folder",
  "version": 1,
  "exportedAt": "2026-12-01T10:15:30.000Z",
  "items": [
    {"id": "tmdb:movie:603", "watched": true, "addedAt": "2026-11-20T18:02:11.125Z"},
    {"id": "tmdb:tv:1399", "watched": false, "addedAt": "2026-11-28T09:40:00.000Z"}
  ]
}
```

| Field | Type | Meaning |
|---|---|---|
| `format` | string | Always `vertep.folder`. |
| `version` | integer | The version of this format. This document describes version `1`. |
| `exportedAt` | string | When the file was exported, as a date (see *Dates*). |
| `items` | array | The titles of the folder, one object each, oldest added first. |

Each object in `items` has these fields:

| Field | Type | Meaning |
|---|---|---|
| `id` | string | The title id: `tmdb:movie:<id>` or `tmdb:tv:<id>`, where `<id>` is the title's TMDB id, a positive decimal number with no sign and no leading zero. |
| `watched` | boolean | Whether the title is marked watched. |
| `addedAt` | string | When the title was added to the folder, as a date (see *Dates*). |

The file holds every title that is in the folder. A title that was removed from the folder
is not in the file. The file holds no title names, posters or other details: the app gets
them from the title search after an import.

A reader ignores a field that this document does not name.

## Dates

A date is ISO 8601 with milliseconds, in UTC: `2026-11-20T18:02:11.125Z`. The app writes
every date in that form, with the date rounded to the nearest millisecond, which is the
precision the app keeps. The app also reads a date without fractional seconds, and a date
with a UTC offset in place of `Z`.

## Import

The app merges an imported file into the personal folder:

- A title that is not in the folder is added, with the file's watched flag and added date.
- A title that is in both the folder and the file is in the folder once afterwards. It is
  watched when either the folder or the file marks it watched, and it keeps the earlier of
  the two added dates.
- A title that was removed from the folder is restored, with the same rules.
- A title that is in the file more than once is merged as one title, with the same rules.

The app skips an item whose `id` is not a valid title id, and an item whose `watched` or
`addedAt` is missing or cannot be read. After an import, the app reports how many titles it
imported and how many items it skipped.

The app imports nothing and shows an error when:

- the file is not JSON, or its `format` is not `vertep.folder`;
- its `version` is not a version the app knows;
- its `items` is not an array.
