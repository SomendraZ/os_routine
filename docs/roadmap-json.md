# Study roadmap JSON

RoutineOS imports a definition with `schema_version: 2`, a `title`, and the four tracks below. Import through **Roadmap → Import Roadmap** or **Settings → Roadmap Manager**. Paste the JSON, review the validation indicators, then preview and confirm. The example is a syntax fixture. It is never imported automatically.

| Track ID | Required display name |
| --- | --- |
| `full_stack` | Full Stack |
| `full_stack_project` | Full Stack Project |
| `dsa` | DSA |
| `gate_cs` | GATE CS |

The app always displays the tracks in that order. Child array order is syllabus order. Use a stable, case-sensitive ID for each node, unique across all tracks in a definition. IDs use 1–120 letters, digits, dots, underscores, or hyphens and begin with a letter or digit. Track IDs are reserved. Titles and names are 1–160 characters.

```json
{
  "schema_version": 2,
  "title": "My study roadmap",
  "tracks": [
    {
      "id": "full_stack",
      "name": "Full Stack",
      "target_date": "2026-12-31",
      "children": [{
        "id": "javascript",
        "type": "subject",
        "name": "JavaScript",
        "children": [{
          "id": "async",
          "type": "chapter",
          "name": "Asynchronous JavaScript",
          "children": [{
            "id": "promises",
            "type": "topic",
            "name": "Promises",
            "children": [{
              "id": "promise-states",
              "type": "subtopic",
              "name": "Promise states",
              "practical": true
            }]
          }]
        }]
      }]
    },
    {
      "id": "full_stack_project",
      "name": "Full Stack Project",
      "children": [{
        "id": "planning",
        "type": "subject",
        "name": "Planning",
        "children": [{
          "id": "requirements",
          "type": "topic",
          "name": "Define project requirements"
        }]
      }]
    },
    {
      "id": "dsa",
      "name": "DSA",
      "target_date": "2027-01-15",
      "children": [{
        "id": "searching",
        "type": "subject",
        "name": "Searching",
        "children": [{
          "id": "binary-search",
          "type": "topic",
          "name": "Binary search",
          "implementation_languages": ["python", "cpp"],
          "problems": true
        }]
      }]
    },
    {
      "id": "gate_cs",
      "name": "GATE CS",
      "target_date": "2027-01-15",
      "revision_start_date": "2027-01-16",
      "children": [{
        "id": "systems",
        "type": "subject",
        "name": "Operating Systems",
        "children": [{
          "id": "deadlock",
          "type": "topic",
          "name": "Deadlock",
          "pyqs": true
        }]
      }]
    }
  ]
}
```

The [machine-readable v2 schema](roadmap.schema.json) describes the recursive definition. RoutineOS also checks cross-node IDs, track-specific practice rules, nesting, and input size.

## Hierarchy and metadata

A track contains subjects. A subject may contain chapters, topics, or subtopics. A chapter may contain topics or subtopics. Topics and subtopics may contain subtopics recursively. Subjects and chapters need at least one trackable descendant. A track can have an empty `children` array. Progress and analytics count only topic or subtopic leaves, once per stable ID. Each project leaf is an independently completable task.

| Field | Applies to | Meaning |
| --- | --- | --- |
| `target_date`, `revision_start_date` | Tracks | Optional calendar date in `YYYY-MM-DD`. Informational only. GATE shows 16 January 2027 when no revision date is supplied. |
| `description` | Tracks and nodes | Optional text of up to 4,000 characters. |
| `resources` | Tracks and nodes | Up to 20 resource descriptions or URLs, each up to 1,000 characters. |
| `implementation_languages` | DSA leaves | An array containing Python (`python`), C++ (`cpp`), or both. Omit it for theory-only topics. |
| `practical` | Full Stack and Full Stack Project leaves | Set to `true` to enable a separate practical implementation checkbox. |
| `problems` | DSA leaves | Set to `true` to record a problems-solved count. |
| `pyqs` | GATE CS leaves | Set to `true` to record a previous-year questions-solved count. |

Definitions are limited to 1 MiB, 5,000 nodes, and 12 levels under a track. Counts are non-negative whole numbers up to 2,147,483,647.

Version 1 definitions can use a track array or a track object keyed by track ID. Legacy `subjects`, `chapters`, `topics`, and `subtopics` arrays are converted recursively to `children`. Legacy tracks that list nodes without a subject wrapper are assigned a stable subject with ID `<track-id>_legacy_subject`. Keep IDs on all source nodes. Unknown versions and contradictory structures are rejected.

## Updates, backups, and sync

Choose **Update roadmap** on an existing card and import the full updated definition. Preserve IDs for the same topics. Definition updates archive missing IDs and preserve stored progress and revision history. Reintroducing the same ID restores its history. Identical definitions are deduplicated. Export a definition to import it again or share it without progress.

A progress backup uses `kind: "routineos_roadmap_progress"`, `backup_version: 1`, the definition, and a progress object keyed by stable node ID. The backup includes archived records and revision history for reference. **Restore progress** validates that the active definition matches, previews the number of matching active records, and applies those current learning, understanding, revision, and practice values atomically after confirmation. It leaves existing revision history intact and records newly changed revision states. Archived records and historical timestamps in backups remain available for reference and are excluded from restore.

Signed-in topic edits are saved to the device before upload. Sync sends one token-checked operation per topic edit. On conflicts, RoutineOS shows the newer saved progress and reports which batch of pending edits could not sync. Imports, updates, restores, and deletes for signed-in accounts require a connection and must resolve pending topic edits first. Local demo data stays on the device or browser origin. Deleting a roadmap removes its progress and revision history only. Export a backup from the confirmation dialog if needed.
