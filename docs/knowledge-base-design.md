# Personal Knowledge Base & LLM Validation Design

## Overview

This document describes the architecture for a personal knowledge base system that combines natural language parsing, symbolic reasoning, and persistent storage to create a ground truth layer for validating LLM outputs.

## Core Concept

Build a tool that:
1. **Parses** natural language into structured facts using OpenNLP
2. **Stores** facts in SQLite with full-text search
3. **Validates** LLM outputs against stored facts
4. **Reasons** over facts using core.logic for contradiction detection and inference

## Architecture

```
┌─────────────────────────────────────────────────────────────┐
│                      User Interface                         │
│  ingest | validate | query | contradictions | export        │
└─────────────────────────────────────────────────────────────┘
                              │
                              ▼
┌─────────────────────────────────────────────────────────────┐
│                    Application Layer                        │
│                                                             │
│  ┌──────────────┐  ┌──────────────┐  ┌──────────────────┐  │
│  │ NLP Parser   │  │ Logic Engine │  │ Validation       │  │
│  │ (OpenNLP)    │  │ (core.logic) │  │ Pipeline         │  │
│  └──────────────┘  └──────────────┘  └──────────────────┘  │
│                                                             │
└─────────────────────────────────────────────────────────────┘
                              │
                              ▼
┌─────────────────────────────────────────────────────────────┐
│                    Storage Layer                            │
│                                                             │
│  ┌──────────────┐  ┌──────────────┐  ┌──────────────────┐  │
│  │ SQLite       │  │ FTS5 Index   │  │ Relation Map     │  │
│  │ (facts.db)   │  │              │  │ (EDN)            │  │
│  └──────────────┘  └──────────────┘  └──────────────────┘  │
│                                                             │
└─────────────────────────────────────────────────────────────┘
```

## Fact Schema

### Database Schema

```sql
CREATE TABLE facts (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    subject TEXT NOT NULL,
    relation TEXT NOT NULL,
    object TEXT NOT NULL,
    source TEXT,
    confidence REAL DEFAULT 1.0,
    context TEXT,
    tags TEXT,
    created_at TEXT DEFAULT (datetime('now')),
    updated_at TEXT DEFAULT (datetime('now')),
    trusted INTEGER DEFAULT 1
);

CREATE INDEX idx_subject ON facts(subject);
CREATE INDEX idx_relation ON facts(relation);
CREATE INDEX idx_object ON facts(object);
CREATE INDEX idx_context ON facts(context);
CREATE INDEX idx_trusted ON facts(trusted);

-- Full text search
CREATE VIRTUAL TABLE fts_facts USING fts5(
    subject, relation, object, source, context,
    content='facts',
    content_rowid='id'
);

-- Triggers to keep FTS in sync
CREATE TRIGGER fts_insert AFTER INSERT ON facts
BEGIN
    INSERT INTO fts_facts(rowid, subject, relation, object, source, context)
    VALUES (new.id, new.subject, new.relation, new.object, new.source, new.context);
END;

CREATE TRIGGER fts_delete AFTER DELETE ON facts
BEGIN
    INSERT INTO fts_facts(fts_facts, rowid, subject, relation, object, source, context)
    VALUES('delete', old.id, old.subject, old.relation, old.object, old.source, old.context);
END;
```

### Fact Representation

```clojure
{:fact/id 1
 :fact/subject "Clojure"
 :fact/relation "created_by"
 :fact/object "Rich Hickey"
 :fact/source "Clojure.org"
 :fact/confidence 0.95
 :fact/context "programming"
 :fact/tags ["clojure" "lisp" "history"]
 :fact/created_at #inst "2025-05-07T00:00:00Z"
 :fact/trusted true}
```

## Relation Normalization

### Problem

Natural language expresses the same relationship many ways:
- "created", "founded", "built", "developed" → `:created_by`
- "is a", "is an", "is a type of" → `:is_a`
- "works at", "employed by", "joined" → `:works_at`

### Solution

Maintain a relation mapping file (`resources/relation-map.edn`):

```clojure
{"created" "created_by"
 "founded" "created_by"
 "built" "created_by"
 "developed" "created_by"
 "is a" "is_a"
 "is an" "is_a"
 "is a type of" "is_a"
 "works at" "works_at"
 "employed by" "works_at"
 "joined" "works_at"
 "located in" "located_in"
 "based in" "located_in"
 "headquartered in" "located_in"}
```

### Normalization Function

```clojure
(defn normalize-relation [verb]
  (or (get relation-map verb)
      (-> verb clojure.string/lower-case clojure.string/replace #" " "_")))
```

## Commands

### ingest

Parse text and store extracted facts:

```bash
./rwe ingest "Clojure was created by Rich Hickey in 2007."
```

Output:
```
Extracted 2 facts:
  1. {:subject "Clojure" :relation "created_by" :object "Rich Hickey"}
  2. {:subject "Clojure" :relation "created_in" :object "2007"}
Stored in facts.db
```

### validate

Check a statement against stored facts:

```bash
./rwe validate "Clojure is a dialect of Java created by James Gosling."
```

Output:
```
Validation Results:
  ❌ Contradiction: "created_by" mismatch
     Stored: Rich Hickey (confidence: 0.95)
     Claimed: James Gosling
  ⚠️ Unknown: "dialect of Java" (not in knowledge base)
  Summary: 1 contradiction, 1 unknown claim
```

### query

Search the knowledge base:

```bash
./rwe query "What do I know about Clojure?"
```

Output:
```
Facts about Clojure (3 found):
  1. Clojure created_by Rich Hickey [source: Clojure.org, confidence: 0.95]
  2. Clojure created_in 2007 [source: Clojure.org, confidence: 0.95]
  3. Clojure is_a Lisp dialect [source: Personal notes, confidence: 1.0]
```

### contradictions

Find conflicting facts in the database:

```bash
./rwe contradictions
```

Output:
```
Contradictions Found:
  1. Subject: "Apple"
     Relation: "founded_by"
     Objects: ["Steve Jobs" (2025-01-01), "Ron Wayne" (2025-03-15)]
     Resolution: Mark one as trusted=false or merge
```

### export

Export facts for backup or sharing:

```bash
./rwe export --format edn --output facts.edn
./rwe export --format csv --output facts.csv
```

## Validation Pipeline

### Types of Validation

| Type | Query Pattern | Example |
|------|---------------|---------|
| **Direct match** | `WHERE subject=? AND relation=? AND object=?` | ✅ Confirmed |
| **Contradiction** | `WHERE subject=? AND relation=? AND object!=?` | ❌ Disputed |
| **Missing fact** | `COUNT WHERE subject=? AND relation=?` = 0 | ⚠️ Unknown |
| **Confidence check** | Compare stored vs claimed confidence | 📊 Uncertain |

### Validation Logic

```clojure
(defn validate-claim [db claim]
  (let [{:keys [subject relation object]} claim
        matches (query-facts db subject relation object)
        contradictions (query-contradictions db subject relation object)
        related (query-related db subject relation)]
    {:claim claim
     :status (cond
               (seq matches) :confirmed
               (seq contradictions) :contradicted
               (seq related) :related-but-different
               :else :unknown)
     :evidence matches
     :contradictions contradictions
     :related related}))
```

## Contradiction Detection

### Same Subject + Relation, Different Object

```clojure
(defn find-contradictions [db]
  (logic/run* [q]
    (logic/fresh [id1 id2 s r o1 o2]
      (fact db id1 s r o1)
      (fact db id2 s r o2)
      (logic/!= id1 id2)
      (logic/!= o1 o2)
      (logic/== q {:subject s
                   :relation r
                   :objects [{:value o1 :id id1}
                             {:value o2 :id id2}]}))))
```

### Mutually Exclusive Relations

```clojure
(def exclusive-pairs
  #{[["is_a" "is_not_a"]
     ["born_in" "died_in"]
     ["works_at" "fired_from"]]})

(defn find-exclusive-contradictions [db]
  (logic/run* [q]
    (logic/fresh [id1 id2 s r1 r2 o1 o2]
      (fact db id1 s r1 o1)
      (fact db id2 s r2 o2)
      (logic/!= id1 id2)
      (membero [r1 r2] exclusive-pairs)
      (logic/== q {:subject s
                   :relations [r1 r2]
                   :objects [o1 o2]}))))
```

## Confidence Scoring

### Factors

| Factor | Weight | Description |
|--------|--------|-------------|
| **Source reliability** | High | Book > Academic > Blog > Social |
| **NLP confidence** | Medium | OpenNLP probability scores |
| **Recency** | Low | Newer facts may override older |
| **Manual trust** | Highest | User-marked trusted/untrusted |
| **Corroboration** | Medium | Multiple sources increase confidence |

### Confidence Calculation

```clojure
(defn calculate-confidence [fact]
  (let [source-weight (get source-weights (:source fact) 0.5)
        nlp-confidence (:nlp-confidence fact 0.8)
        trust-multiplier (if (:trusted fact) 1.0 0.5)
        corroboration-bonus (count-corroborating-sources fact)]
    (min 1.0
         (* source-weight nlp-confidence trust-multiplier
            (+ 1.0 (* 0.1 corroboration-bonus))))))
```

## Temporal Facts

### Problem

Facts change over time:
- "X was CEO of Y" (2010-2020)
- "X is CEO of Y" (2020-present)

### Solution

Add temporal columns:

```sql
ALTER TABLE facts ADD COLUMN valid_from TEXT;
ALTER TABLE facts ADD COLUMN valid_to TEXT;
```

Query with temporal awareness:

```clojure
(defn query-facts-at [db subject relation time]
  (query db "SELECT * FROM facts
             WHERE subject = ? AND relation = ?
             AND (valid_from IS NULL OR valid_from <= ?)
             AND (valid_to IS NULL OR valid_to >= ?)"
         [subject relation time time]))
```

## Context & Disambiguation

### Problem

"Apollo" could mean:
- NASA space program
- Greek god
- Theater chain
- Investment firm

### Solution

Require context for ambiguous subjects:

```clojure
{:fact/subject "Apollo"
 :fact/relation "launched"
 :fact/object "Saturn V"
 :fact/context "space program"
 :fact/disambiguation "NASA Apollo program, not Greek mythology"}
```

## Implementation Roadmap

### Phase 1: Storage Layer
- [ ] SQLite database initialization
- [ ] Fact CRUD operations
- [ ] FTS5 integration
- [ ] Relation map loading

### Phase 2: Ingestion Pipeline
- [ ] Enhanced NLP parsing (multi-sentence)
- [ ] Relation normalization
- [ ] Source tracking
- [ ] Confidence scoring

### Phase 3: Validation
- [ ] Claim extraction from LLM outputs
- [ ] Direct match validation
- [ ] Contradiction detection
- [ ] Unknown claim flagging

### Phase 4: Reasoning
- [ ] core.logic integration for inference
- [ ] Transitive relationship discovery
- [ ] Contradiction detection engine
- [ ] Confidence-based conflict resolution

### Phase 5: Interface
- [ ] CLI commands (ingest, validate, query, contradictions, export)
- [ ] Batch import from files
- [ ] Export formats (EDN, CSV, JSON)
- [ ] Interactive REPL mode

## Design Decisions

### Why SQLite?
- Single file, zero configuration
- FTS5 built-in
- Portable across platforms
- Scales to millions of rows
- Works offline

### Why core.logic?
- Declarative queries
- Pattern matching over facts
- Contradiction detection
- Transitive reasoning
- Complements SQLite (not replaces)

### Why Not Just Use an LLM?
- LLMs hallucinate; facts are ground truth
- LLMs can't show their work; facts are auditable
- LLMs change; facts persist
- LLMs are expensive; facts are free to query

## Risks & Mitigations

| Risk | Impact | Mitigation |
|------|--------|------------|
| NLP parsing errors | High | Manual review workflow, confidence thresholds |
| Relation normalization gaps | Medium | Extensible mapping file, fallback to raw verbs |
| Contradiction explosion | Medium | Trust scores, manual resolution workflow |
| Scale limitations | Low | SQLite handles millions; core.logic for small subsets |
| Context loss | High | Mandatory context field, disambiguation prompts |
