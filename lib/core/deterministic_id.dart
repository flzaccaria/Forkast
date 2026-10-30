/// Deterministic row ids for repeatable, cross-device-convergent imports.
///
/// The project's rule is client-generated UUIDs on every insert (ADR-003), and
/// for user actions a random v4 is right: two devices creating "a dish" create
/// two distinct dishes. Bulk *content* import (FR-36) is the opposite case —
/// the same CSV row imported twice, or on two devices at once, must be **one**
/// row. Deriving the id from the row's natural key (household + seed_key) makes
/// that convergence structural instead of racy:
///
///  * a re-run computes the same id and finds the row already there;
///  * two devices importing the same batch offline both insert id X, so once
///    the queues flush the second `INSERT` fails on the primary key (class 23),
///    which `isFatalUploadError` skips — and the sync-down leaves exactly one
///    row, identical on both devices.
///
/// The shopping list's generated rows (FR-21) use it for the same reason: they
/// are derived content, one row per (list, ingredient), and two devices
/// regenerating at once must write the same row instead of one list each.
///
/// UUID v5 (SHA-1, namespaced) is used so the output is a valid UUID for the
/// Postgres `uuid` columns and is stable across platforms and app versions.
library;

import 'package:uuid/uuid.dart';

/// Fixed namespace for every Forkast deterministic id. Arbitrary but **frozen**:
/// changing it changes every derived id, which would duplicate previously
/// imported content instead of converging on it.
const String forkastIdNamespace = 'a2f5c1d3-9e64-4b8a-8f27-6c31d0b7e45a';

const _uuid = Uuid();

/// UUID v5 derived from ([kind], [householdId], [key]).
///
/// [kind] namespaces the entity ("dish", "ingredient", …) so a dish and an
/// ingredient sharing a seed_key never collide. The separator is `|`, which the
/// slug convention ([slugify]) can never produce.
String deterministicId({
  required String kind,
  required String householdId,
  required String key,
}) =>
    _uuid.v5(forkastIdNamespace, '$kind|$householdId|$key');
