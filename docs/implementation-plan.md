# Dynamic Knowledge Base Implementation Plan

## Problem Statement

The original design proposed a static `resources/relation-map.edn` file mapping natural language verbs to canonical relations. This approach is fundamentally flawed:

- **Not dynamic** - Every new relation synonym requires editing a file and restarting
- **No provenance** - No record of who added a mapping, when, or why
- **No confidence** - All mappings treated as equally certain
- **No discovery** - System cannot suggest new relations from observed verbs
- **LLM-unfriendly** - An LLM cannot edit an EDN file at runtime
- **No hierarchy** - Cannot express that `:founded_by` is a subtype of `:created_by`
- **No inverse relations** - Cannot express that `:created_by` inverse is `:creator_of`

**Goal**: A dynamic knowledge base where relations are first-class entities stored in SQLite, editable at runtime by both humans and LLMs.

---

## Architecture

```
+-------------------------------------------------------------+
|                      User Interface                         |
|  ingest | validate | query | relations | contradictions     |
|  markdown | documents                                       |
+-------------------------------------------------------------+
                               |
                               v
+-------------------------------------------------------------+
|                    Application Layer                        |
|                                                             |
|  +--------------+  +--------------+  +------------------+   |
|  | NLP Parser   |  | Relation     |  | Validation       |   |
|  | (OpenNLP)    |  | Registry     |  | Pipeline         |   |
|  +--------------+  | (SQLite CRUD)|  +------------------+   |
|                    +--------------+                         |
|  +--------------+  +--------------+                         |
|  | Fact Store   |  | Reasoning    |                         |
|  | (SQLite)     |  | (core.logic) |                         |
|  +--------------+  +--------------+                         |
|                                                             |
|  +--------------+                                           |
|  | Markdown       |                                         |
|  | Parser         |                                         |
|  | (commonmark)   |                                         |
|  +--------------+                                           |
+-------------------------------------------------------------+
                               |
                               v
+-------------------------------------------------------------+
|                    Storage Layer (SQLite)                   |
|                                                             |
|  facts  |  relations  |  relation_aliases  |  sources       |
|  exclusive_pairs  |  documents                               |
+-------------------------------------------------------------+
```

---

## SQLite Schema

```sql
-- Canonical relation definitions (first-class entities)
CREATE TABLE relations (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    canonical TEXT NOT NULL UNIQUE,
    description TEXT,
    category TEXT,
    active INTEGER DEFAULT 1,
    created_at TEXT DEFAULT (datetime('now'))
);

-- Surface-form aliases (synonyms) mapped to canonical relations
CREATE TABLE relation_aliases (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    surface TEXT NOT NULL UNIQUE,
    relation_id INTEGER NOT NULL REFERENCES relations(id),
    source TEXT DEFAULT 'human',       -- 'human', 'llm', 'system', 'inferred'
    confidence REAL DEFAULT 0.9,
    created_at TEXT DEFAULT (datetime('now'))
);

-- Facts (triples)
CREATE TABLE facts (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    subject TEXT NOT NULL,
    relation TEXT NOT NULL,            -- stores canonical relation name
    object TEXT NOT NULL,
    source TEXT,
    confidence REAL DEFAULT 0.8,
    context TEXT,
    tags TEXT,                         -- JSON array
    valid_from TEXT,
    valid_to TEXT,
    created_at TEXT DEFAULT (datetime('now')),
    trusted INTEGER DEFAULT 1
);

CREATE INDEX idx_facts_subject ON facts(subject);
CREATE INDEX idx_facts_relation ON facts(relation);
CREATE INDEX idx_facts_object ON facts(object);
CREATE INDEX idx_facts_context ON facts(context);
CREATE INDEX idx_facts_trusted ON facts(trusted);
CREATE INDEX idx_facts_subject_relation ON facts(subject, relation);

-- Full text search
CREATE VIRTUAL TABLE fts_facts USING fts5(
    subject, relation, object, source, context,
    content='facts',
    content_rowid='id'
);

-- Sources registry
CREATE TABLE sources (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL UNIQUE,
    reliability REAL DEFAULT 0.5,      -- 0.0 - 1.0
    type TEXT                          -- 'book', 'blog', 'llm', 'human', 'academic'
);

-- Mutually exclusive relation pairs (for contradiction detection)
CREATE TABLE exclusive_pairs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    relation_a TEXT NOT NULL REFERENCES relations(canonical),
    relation_b TEXT NOT NULL REFERENCES relations(canonical),
    reason TEXT,
    UNIQUE(relation_a, relation_b)
);

-- Documents (ingested markdown files with YAML front matter)
CREATE TABLE documents (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    path TEXT NOT NULL UNIQUE,           -- file path on disk
    title TEXT,                          -- from YAML front matter
    author TEXT,
    created_date TEXT,                   -- from YAML front matter or file mtime
    modified_date TEXT,                  -- file mtime at last ingestion
    content_hash TEXT NOT NULL,          -- SHA-256 of file content (dedup)
    metadata TEXT,                       -- full YAML front matter as JSON
    body TEXT,                           -- markdown body (without front matter)
    word_count INTEGER,
    ingested_at TEXT DEFAULT (datetime('now')),
    source TEXT DEFAULT 'file'
);

CREATE INDEX idx_documents_title ON documents(title);
CREATE INDEX idx_documents_author ON documents(author);
CREATE INDEX idx_documents_content_hash ON documents(content_hash);

-- Facts extracted from documents (link back to source)
-- The facts table's `source` column stores the document path or title
-- for provenance tracking.

-- Triggers to keep FTS in sync
CREATE TRIGGER fts_insert AFTER INSERT ON facts
BEGIN
    INSERT INTO fts_facts(rowid, subject, relation, object, source, context)
    VALUES (new.id, new.subject, new.relation, new.object, new.source, new.context);
END;

CREATE TRIGGER fts_update AFTER UPDATE ON facts
BEGIN
    INSERT INTO fts_facts(fts_facts, rowid, subject, relation, object, source, context)
    VALUES('delete', old.id, old.subject, old.relation, old.object, old.source, old.context);
    INSERT INTO fts_facts(rowid, subject, relation, object, source, context)
    VALUES (new.id, new.subject, new.relation, new.object, new.source, new.context);
END;

CREATE TRIGGER fts_delete AFTER DELETE ON facts
BEGIN
    INSERT INTO fts_facts(fts_facts, rowid, subject, relation, object, source, context)
    VALUES('delete', old.id, old.subject, old.relation, old.object, old.source, old.context);
END;
```

---

## Core Namespaces

### 1. `rwe.db` - SQLite Connection & Initialization

```clojure
(ns rwe.db
  "SQLite database connection, initialization, and lifecycle."
  (:require [next.jdbc :as jdbc]
            [next.jdbc.sql :as sql]
            [clojure.java.io :as io]))

(defonce ^:private conn nil)

(defn db-path []
  (str (System/getProperty "user.dir") "/data/facts.db"))

(defn- ensure-dir []
  (.mkdirs (io/file (io/file (db-path) ".."))))

(defn init-db
  "Create or open the knowledge base database.
   Creates tables if they don't exist (safe to call repeatedly)."
  []
  (ensure-dir)
  (let [ds (next.jdbc.connection/->SqliteDataSource (db-path))]
    (jdbc/with-transaction [tx ds]
      ;; relations
      (jdbc/execute! tx ["
        CREATE TABLE IF NOT EXISTS relations (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          canonical TEXT NOT NULL UNIQUE,
          description TEXT,
          category TEXT,
          active INTEGER DEFAULT 1,
          created_at TEXT DEFAULT (datetime('now'))
        )"])
      ;; relation_aliases
      (jdbc/execute! tx ["
        CREATE TABLE IF NOT EXISTS relation_aliases (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          surface TEXT NOT NULL UNIQUE,
          relation_id INTEGER NOT NULL REFERENCES relations(id),
          source TEXT DEFAULT 'human',
          confidence REAL DEFAULT 0.9,
          created_at TEXT DEFAULT (datetime('now'))
        )"])
      ;; facts
      (jdbc/execute! tx ["
        CREATE TABLE IF NOT EXISTS facts (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          subject TEXT NOT NULL,
          relation TEXT NOT NULL,
          object TEXT NOT NULL,
          source TEXT,
          confidence REAL DEFAULT 0.8,
          context TEXT,
          tags TEXT,
          valid_from TEXT,
          valid_to TEXT,
          created_at TEXT DEFAULT (datetime('now')),
          trusted INTEGER DEFAULT 1
        )"])
      ;; indexes
      (jdbc/execute! tx ["CREATE INDEX IF NOT EXISTS idx_facts_subject ON facts(subject)"])
      (jdbc/execute! tx ["CREATE INDEX IF NOT EXISTS idx_facts_relation ON facts(relation)"])
      (jdbc/execute! tx ["CREATE INDEX IF NOT EXISTS idx_facts_object ON facts(object)"])
      (jdbc/execute! tx ["CREATE INDEX IF NOT EXISTS idx_facts_subject_relation ON facts(subject, relation)"])
      ;; sources
      (jdbc/execute! tx ["
        CREATE TABLE IF NOT EXISTS sources (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL UNIQUE,
          reliability REAL DEFAULT 0.5,
          type TEXT
        )"])
      ;; exclusive_pairs
      (jdbc/execute! tx ["
        CREATE TABLE IF NOT EXISTS exclusive_pairs (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          relation_a TEXT NOT NULL REFERENCES relations(canonical),
          relation_b TEXT NOT NULL REFERENCES relations(canonical),
          reason TEXT,
          UNIQUE(relation_a, relation_b)
        )"])
      ;; FTS5
      (jdbc/execute! tx ["
        CREATE VIRTUAL TABLE IF NOT EXISTS fts_facts USING fts5(
          subject, relation, object, source, context,
          content='facts', content_rowid='id'
        )"])
      ;; FTS triggers (ignore if already exist)
      (try
        (jdbc/execute! tx ["
          CREATE TRIGGER fts_insert AFTER INSERT ON facts
          BEGIN
            INSERT INTO fts_facts(rowid, subject, relation, object, source, context)
            VALUES (new.id, new.subject, new.relation, new.object, new.source, new.context)
          END"])
        (catch Exception _))
      (try
        (jdbc/execute! tx ["
          CREATE TRIGGER fts_update AFTER UPDATE ON facts
          BEGIN
            INSERT INTO fts_facts(fts_facts, rowid, subject, relation, object, source, context)
            VALUES('delete', old.id, old.subject, old.relation, old.object, old.source, old.context);
            INSERT INTO fts_facts(rowid, subject, relation, object, source, context)
            VALUES (new.id, new.subject, new.relation, new.object, new.source, new.context)
          END"])
        (catch Exception _))
      (try
        (jdbc/execute! tx ["
          CREATE TRIGGER fts_delete AFTER DELETE ON facts
          BEGIN
            INSERT INTO fts_facts(fts_facts, rowid, subject, relation, object, source, context)
            VALUES('delete', old.id, old.subject, old.relation, old.object, old.source, old.context)
          END"])
        (catch Exception _)))
    (reset! conn ds)
    ds))

(defn get-db [] @conn)

(defn close-db []
  (when-let [ds @conn]
    (reset! conn nil)))
```

### 2. `rwe.relations` - Dynamic Relation Registry

This is the key namespace that replaces `relation-map.edn` entirely.

```clojure
(ns rwe.relations
  "Dynamic relation registry backed by SQLite.
   Relations are first-class entities that can be added, merged,
   aliased, and deprecated at runtime by humans or LLMs."
  (:require [next.jdbc :as jdbc]
            [next.jdbc.sql :as sql]
            [clojure.string :as str]))

;; -- Canonical Relations --

(defn add-relation
  "Register a new canonical relation.

   Args:
     ds        - next.jdbc datasource
     canonical - canonical relation name (e.g. \"created_by\")
     opts      - :description, :category

   Returns:
     The inserted relation row"
  [ds canonical & {:keys [description category]}]
  (let [row {:canonical canonical
             :description (or description "")
             :category (or category "general")}]
    (try
      (sql/insert! ds :relations row)
      (catch Exception e
        (if (str/includes? (ex-message e) "UNIQUE constraint")
          (sql/query ds ["SELECT * FROM relations WHERE canonical = ?" canonical])
          (throw e))))))

(defn deactivate-relation
  "Soft-delete a relation by marking it inactive."
  [ds canonical]
  (sql/update! ds :relations {:active 0} ["canonical = ?" canonical]))

(defn list-relations
  "List all active canonical relations."
  [ds]
  (sql/query ds ["SELECT canonical, description, category, created_at
                   FROM relations WHERE active = 1 ORDER BY canonical"]))

(defn get-relation-id
  "Get the internal ID for a canonical relation."
  [ds canonical]
  (:id (first (sql/query ds ["SELECT id FROM relations WHERE canonical = ?" canonical]))))

;; -- Aliases (Synonyms) --

(defn add-alias
  "Add a surface-form alias to a canonical relation.

   Args:
     ds        - next.jdbc datasource
     surface   - natural language verb (e.g. \"founded\")
     canonical - canonical relation name (e.g. \"created_by\")
     opts      - :source, :confidence

   Returns:
     The inserted alias row"
  [ds surface canonical & {:keys [source confidence]}]
  (when-let [rel-id (get-relation-id ds canonical)]
    (let [row {:surface (str/lower-case surface)
               :relation_id rel-id
               :source (or source "human")
               :confidence (or confidence 0.9)}]
      (try
        (sql/insert! ds :relation_aliases row)
        (catch Exception e
          (if (str/includes? (ex-message e) "UNIQUE constraint")
            (sql/update! ds :relation_aliases
                         {:source (:source row) :confidence (:confidence row)}
                         ["surface = ?" (:surface row)])
            (throw e)))))))

(defn normalize-relation
  "Look up a surface verb and return the canonical relation.
   Falls back to lowercased, underscored verb if no alias found.

   Args:
     ds   - next.jdbc datasource
     verb - natural language verb phrase

   Returns:
     Canonical relation string"
  [ds verb]
  (let [surface (str/lower-case verb)]
    (or (:canonical (first (sql/query ds
          ["SELECT r.canonical
            FROM relation_aliases a
            JOIN relations r ON a.relation_id = r.id
            WHERE a.surface = ? AND r.active = 1" surface])))
        ;; Fallback: convert to snake_case
        (str/replace surface #" " "_"))))

(defn merge-relations
  "Merge source relation into target.
   Deactivates source, adds its canonical name as an alias of target.
   Updates all facts pointing to source to use target.

   Args:
     ds     - next.jdbc datasource
     source - canonical name to merge from
     target - canonical name to merge into"
  [ds source target]
  (jdbc/with-transaction [tx ds]
    ;; Retarget facts
    (jdbc/execute! tx ["UPDATE facts SET relation = ? WHERE relation = ?" target source])
    ;; Retarget aliases
    (when-let [target-id (get-relation-id tx target)]
      (jdbc/execute! tx ["UPDATE relation_aliases SET relation_id = ? WHERE relation_id = (SELECT id FROM relations WHERE canonical = ?)"
                         target-id source]))
    ;; Deactivate source
    (sql/update! tx :relations {:active 0} ["canonical = ?" source])))

(defn suggest-new-relations
  "Find verbs that have no alias mapping.
   Call this with verbs observed during ingestion.

   Args:
     ds             - next.jdbc datasource
     observed-verbs - collection of verb strings

   Returns:
     Collection of unmapped verb strings"
  [ds observed-verbs]
  (let [known (set (map :surface
                        (sql/query ds ["SELECT surface FROM relation_aliases"])))]
    (remove known (map str/lower-case observed-verbs))))

(defn list-aliases
  "List all aliases for a given canonical relation."
  [ds canonical]
  (sql/query ds
    ["SELECT a.surface, a.source, a.confidence, a.created_at
      FROM relation_aliases a
      JOIN relations r ON a.relation_id = r.id
      WHERE r.canonical = ? AND r.active = 1
      ORDER BY a.confidence DESC" canonical]))

(defn list-all-aliases
  "List every alias grouped by canonical relation."
  [ds]
  (sql/query ds
    ["SELECT r.canonical, a.surface, a.source, a.confidence
      FROM relation_aliases a
      JOIN relations r ON a.relation_id = r.id
      WHERE r.active = 1
      ORDER BY r.canonical, a.confidence DESC"]))

;; -- Exclusive Pairs --

(defn add-exclusive-pair
  "Declare two relations as mutually exclusive."
  [ds rel-a rel-b & {:keys [reason]}]
  (try
    (sql/insert! ds :exclusive_pairs
                 {:relation_a rel-a
                  :relation_b rel-b
                  :reason (or reason "")})
    (catch Exception e
      (when-not (str/includes? (ex-message e) "UNIQUE constraint")
        (throw e)))))

(defn list-exclusive-pairs
  "List all exclusive relation pairs."
  [ds]
  (sql/query ds ["SELECT relation_a, relation_b, reason FROM exclusive_pairs"]))
```

### 3. `rwe.facts` - Fact Storage & Retrieval

```clojure
(ns rwe.facts
  "Fact CRUD operations with relation normalization."
  (:require [next.jdbc :as jdbc]
            [next.jdbc.sql :as sql]
            [cheshire.core :as json]
            [clojure.string :as str]
            [rwe.relations :as relations]))

(defn add-fact
  "Store a new fact, normalizing the verb to a canonical relation.

   Args:
     ds      - next.jdbc datasource
     subject - subject entity
     verb    - natural language verb (normalized via registry)
     object  - object entity
     opts    - :source, :confidence, :context, :tags, :valid-from, :valid-to

   Returns:
     The inserted fact row"
  [ds subject verb object & {:keys [source confidence context tags valid-from valid-to]}]
  (let [relation (relations/normalize-relation ds verb)
        row (cond-> {:subject subject
                     :relation relation
                     :object object}
              source (assoc :source source)
              confidence (assoc :confidence confidence)
              context (assoc :context context)
              tags (assoc :tags (json/generate-string tags))
              valid-from (assoc :valid_from valid-from)
              valid-to (assoc :valid_to valid-to))]
    (sql/insert! ds :facts row)))

(defn query-facts
  "Query facts by subject, relation, and/or object.
   Omitted keys act as wildcards.

   Args:
     ds      - next.jdbc datasource
     pattern - map with optional :subject, :relation, :object

   Returns:
     Sequence of fact maps"
  [ds {:keys [subject relation object trusted-only?]}]
  (let [clauses (cond-> []
                  subject (conj "subject = ?")
                  relation (conj "relation = ?")
                  object (conj "object = ?")
                  trusted-only? (conj "trusted = 1"))
        params (cond-> []
                 subject (conj subject)
                 relation (conj relation)
                 object (conj object))
        where (if (seq clauses)
                (str "WHERE " (str/join " AND " clauses))
                "")]
    (sql/query ds [(str "SELECT * FROM facts " where " ORDER BY created_at DESC") params])))

(defn search-facts
  "Full-text search across facts."
  [ds query-string]
  (sql/query ds
    ["SELECT f.* FROM facts f
      JOIN fts_facts ft ON f.id = ft.rowid
      WHERE fts_facts MATCH ?
      ORDER BY rank" query-string]))

(defn find-contradictions
  "Find facts with same subject+relation but different objects.
   Returns pairs of conflicting facts.

   Returns:
     Sequence of {:subject ? :relation ? :object-a ? :object-b :id-a ? :id-b ?}"
  [ds]
  (sql/query ds
    ["SELECT f1.subject, f1.relation,
             f1.object as object_a, f2.object as object_b,
             f1.id as id_a, f2.id as id_b,
             f1.confidence as conf_a, f2.confidence as conf_b,
             f1.created_at as created_a, f2.created_at as created_b
      FROM facts f1
      JOIN facts f2 ON f1.subject = f2.subject
                   AND f1.relation = f2.relation
                   AND f1.object != f2.object
                   AND f1.id < f2.id
      WHERE f1.trusted = 1 AND f2.trusted = 1
      ORDER BY f1.subject, f1.relation"]))

(defn find-exclusive-contradictions
  "Find facts that violate exclusive relation pairs.
   Delegates to core.logic for the actual reasoning (see rwe.logic)."
  [ds]
  (let [pairs (relations/list-exclusive-pairs ds)]
    (mapcat (fn [{:keys [relation_a relation_b]}]
              (sql/query ds
                ["SELECT f1.subject, f1.relation as rel_a, f1.object as obj_a,
                         f2.relation as rel_b, f2.object as obj_b,
                         f1.id as id_a, f2.id as id_b
                  FROM facts f1
                  JOIN facts f2 ON f1.subject = f2.subject
                               AND f1.object = f2.object
                               AND f1.id != f2.id
                  WHERE f1.relation = ? AND f2.relation = ?
                    AND f1.trusted = 1 AND f2.trusted = 1"
                 relation_a relation_b]))
            pairs)))

(defn delete-fact
  "Delete a fact by ID."
  [ds id]
  (sql/delete! ds :facts {:id id}))

(defn update-fact-trust
  "Mark a fact as trusted or untrusted."
  [ds id trusted?]
  (sql/update! ds :facts {:trusted (if trusted? 1 0)} {:id id}))

(defn count-facts
  "Total fact count."
  [ds]
  (:count (first (sql/query ds ["SELECT COUNT(*) as count FROM facts"]))))
```

### 4. `rwe.logic` - core.logic Reasoning Engine

This is where core.logic shines: contradiction detection, transitive inference, and rule-based reasoning over facts loaded from SQLite.

```clojure
(ns rwe.logic
  "core.logic reasoning over facts.
   Loads facts from SQLite into logic variables, then runs
   contradiction detection, transitive inference, and rule-based queries."
  (:require [clojure.core.logic :as logic]
            [clojure.core.logic.fd :as fd]
            [rwe.facts :as facts]
            [rwe.relations :as relations]))

;; -- Fact Loading --

(defn facts->logic-db
  "Load facts from SQLite into a structure suitable for core.logic predicates."
  [ds]
  (facts/query-facts ds {:trusted-only? true}))

(defn exclusive-pairs->logic
  "Load exclusive pairs from SQLite."
  [ds]
  (set (map (fn [{:keys [relation_a relation_b]}]
              [relation_a relation_b])
            (relations/list-exclusive-pairs ds))))

;; -- Logic Predicates --

(defn fact
  "Logic predicate: fact exists with given subject, relation, object, id."
  [facts-db id s r o]
  (logic/membero {:id id :subject s :relation r :object o} facts-db))

(defn exclusive-rel
  "Logic predicate: two relations are mutually exclusive."
  [exclusive-pairs r1 r2]
  (logic/membero [r1 r2] exclusive-pairs))

;; -- Contradiction Detection --

(defn find-contradictions-logic
  "Find contradictions using core.logic:
   Same subject + relation, different object, both trusted."
  [ds]
  (let [facts-db (facts->logic-db ds)]
    (logic/run* [q]
      (logic/fresh [id1 id2 s r o1 o2]
        (fact facts-db id1 s r o1)
        (fact facts-db id2 s r o2)
        (logic/!= id1 id2)
        (logic/!= o1 o2)
        (logic/== q {:subject s
                     :relation r
                     :objects [{:value o1 :id id1}
                               {:value o2 :id id2}]})))))

(defn find-exclusive-contradictions-logic
  "Find facts violating exclusive relation pairs using core.logic."
  [ds]
  (let [facts-db (facts->logic-db ds)
        exclusives (exclusive-pairs->logic ds)]
    (logic/run* [q]
      (logic/fresh [id1 id2 s r1 r2 o1 o2]
        (fact facts-db id1 s r1 o1)
        (fact facts-db id2 s r2 o2)
        (logic/!= id1 id2)
        (exclusive-rel exclusives r1 r2)
        (logic/== q {:subject s
                     :relations [r1 r2]
                     :objects [o1 o2]
                     :ids [id1 id2]})))))

;; -- Transitive Inference --

(defn transitive-relations
  "Define which relations are transitive.
   e.g. if A :is_a B and B :is_a C, then A :is_a C."
  []
  #{:is_a :part_of :located_in})

(defn infer-transitive
  "Find transitive inferences:
   If A rel B and B rel C, infer A rel C (for transitive relations)."
  [ds]
  (let [facts-db (facts->logic-db ds)
        transitive (transitive-relations)]
    (logic/run* [q]
      (logic/fresh [s m o r]
        (fact facts-db _ s r m)
        (fact facts-db _ m r o)
        (logic/membero r transitive)
        (logic/== q {:subject s :relation r :object o :inferred true})))))

;; -- Confidence-Based Conflict Resolution --

(defn resolve-contradiction
  "Given two conflicting facts, recommend which to keep based on confidence."
  [fact-a fact-b]
  (let [conf-a (:confidence fact-a 0.5)
        conf-b (:confidence fact-b 0.5)]
    (cond
      (> conf-a conf-b) {:keep (:id fact-a) :discard (:id fact-b) :reason "higher confidence"}
      (> conf-b conf-a) {:keep (:id fact-b) :discard (:id fact-a) :reason "higher confidence"}
      :else {:keep nil :discard nil :reason "equal confidence - manual review needed"})))
```

### 5. `rwe.ingest` - NLP Ingestion Pipeline

```clojure
(ns rwe.ingest
  "Parse natural language, extract facts, store them.
   Tracks unknown verbs for relation registry suggestions."
  (:require [rwe.nlp-logic :as nlp]
            [rwe.facts :as facts]
            [rwe.relations :as relations]))

(defn ingest-text
  "Parse text, extract facts, and store them.

   Args:
     ds   - next.jdbc datasource
     text - natural language text
     opts - :source

   Returns:
     {:stored [...facts...]
      :unknown-verbs [...]
      :new-relations [...]}"
  [ds text & {:keys [source]}]
  (let [{:keys [subject verb object]} (nlp/extract-subject-verb-object text)]
    (cond
      (and subject verb object)
      (let [normalized (relations/normalize-relation ds verb)
            existing-rels (set (map :canonical (relations/list-relations ds)))
            fact (facts/add-fact ds subject verb object :source source)
            new-rel? (and (not (contains? existing-rels normalized))
                          ;; If the fallback snake_case created a new relation name
                          ;; that doesn't exist in the registry, flag it
                          (nil? (relations/get-relation-id ds normalized)))]
        {:stored [fact]
         :unknown-verbs (when new-rel? [verb])
         :new-relations (when new-rel? [normalized])})

      (and subject verb)
      {:stored [] :unknown-verbs [verb] :new-relations []}

      :else
      {:stored [] :unknown-verbs [] :new-relations []})))

(defn ingest-batch
  "Ingest multiple sentences.

   Returns:
     {:total int :stored int :unknown-verbs set}"
  [ds sentences & {:keys [source]}]
  (let [results (map #(ingest-text ds % :source source) sentences)
        stored (reduce + (map #(count (:stored %)) results))
        unknown (into #{} (mapcat :unknown-verbs results))]
    {:total (count sentences)
     :stored stored
     :unknown-verbs unknown}))
```

### 6. `rwe.validate` - Claim Validation

```clojure
(ns rwe.validate
  "Validate claims against stored facts."
  (:require [rwe.facts :as facts]
            [rwe.relations :as relations]
            [rwe.nlp-logic :as nlp]))

(defn validate-claim
  "Check a single claim against the knowledge base.

   Args:
     ds    - next.jdbc datasource
     claim - {:subject \"X\" :verb/ :relation \"Y\" :object \"Z\"}

   Returns:
     {:claim {:subject ... :relation ... :object ...}
      :status :confirmed | :contradicted | :exclusive-contradicted | :unknown
      :evidence [...]
      :contradictions [...]}"
  [ds {:keys [subject verb relation object]}]
  (let [canonical (relations/normalize-relation ds (or verb relation))
        normalized {:subject subject :relation canonical :object object}
        matches (facts/query-facts ds normalized)
        contradictions (facts/query-facts ds {:subject subject :relation canonical})
        ;; Filter out exact matches
        contradictions (remove #(= (:object %) object) contradictions)]
    {:claim normalized
     :status (cond
               (seq matches) :confirmed
               (seq contradictions) :contradicted
               :else :unknown)
     :evidence matches
     :contradictions contradictions}))

(defn validate-text
  "Parse text and validate each extracted claim."
  [ds text]
  (let [{:keys [subject verb object]} (nlp/extract-subject-verb-object text)]
    (if (and subject verb object)
      (validate-claim ds {:subject subject :verb verb :object object})
      {:status :unparseable :text text})))
```

### 7. `rwe.seed` - Bootstrap Default Data

```clojure
(ns rwe.seed
  "Bootstrap the knowledge base with default relations and sources."
  (:require [next.jdbc.sql :as sql]
            [rwe.relations :as relations]))

(def default-relations
  [{:canonical "created_by"
    :description "Who created or founded something"
    :category "origin"
    :aliases ["created" "founded" "built" "developed" "established"]}
   {:canonical "is_a"
    :description "Type or class membership"
    :category "taxonomy"
    :aliases ["is a" "is an" "is a type of" "is a kind of"]}
   {:canonical "works_at"
    :description "Employment relationship"
    :category "employment"
    :aliases ["works at" "employed by" "joined" "works for"]}
   {:canonical "located_in"
    :description "Geographic or physical location"
    :category "location"
    :aliases ["located in" "based in" "headquartered in" "situated in"]}
   {:canonical "born_in"
    :description "Birth year or location"
    :category "biography"
    :aliases ["born" "birth year" "birth place"]}
   {:canonical "part_of"
    :description "Part-whole relationship"
    :category "meronomy"
    :aliases ["part of" "belongs to" "member of"]}])

(def default-sources
  [{:name "human" :reliability 1.0 :type "human"}
   {:name "llm" :reliability 0.6 :type "llm"}
   {:name "book" :reliability 0.9 :type "book"}
   {:name "blog" :reliability 0.5 :type "blog"}
   {:name "academic" :reliability 0.95 :type "academic"}])

(def default-exclusive-pairs
  [{:a "is_a" :b "is_not_a" :reason "Contradictory type assertions"}
   {:a "born_in" :b "died_in" :reason "Cannot be born and die in the same event"}])

(defn seed-db [ds]
  ;; Sources
  (doseq [s default-sources]
    (try
      (sql/insert! ds :sources s)
      (catch Exception _))) ;; skip if exists
  ;; Relations + aliases
  (doseq [{:keys [canonical description category aliases]} default-relations]
    (relations/add-relation ds canonical
                            :description description
                            :category category)
    (doseq [alias aliases]
      (relations/add-alias ds alias canonical
                           :source "system"
                           :confidence 1.0)))
  ;; Exclusive pairs
  (doseq [{:keys [a b reason]} default-exclusive-pairs]
    (relations/add-exclusive-pair ds a b :reason reason)))
```

### 8. `rwe.markdown` - Markdown Parser with YAML Front Matter

Parses markdown files using commonmark-java (already in deps.edn), extracts YAML front matter as structured metadata, and returns the body text for NLP fact extraction.

**Library already in deps.edn:**
- `org.commonmark/commonmark` v0.27.1 - core parser
- `org.commonmark/commonmark-ext-yaml-front-matter` v0.27.1 - YAML front matter support

**Java API (commonmark-java):**
- `Parser.builder().extensions(List.of(YamlFrontMatterExtension.create())).build()` - creates parser
- `parser.parse(String)` - returns `Document` AST node
- `YamlFrontMatterVisitor` - extracts `Map<String, List<String>>` via `getData()`
- `document.accept(visitor)` - runs visitor over AST

```clojure
(ns rwe.markdown
  "Parse markdown files with YAML front matter using commonmark-java.
   Extracts metadata from front matter and body text for NLP fact extraction."
  (:require [clojure.java.io :as io]
            [clojure.string :as str]
            [next.jdbc.sql :as sql]
            [rwe.ingest :as ingest])
  (:import [org.commonmark.parser Parser]
           [org.commonmark.ext.front.matter YamlFrontMatterExtension
                                            YamlFrontMatterVisitor]
           [java.security MessageDigest]
           [java.nio.file Files Paths]))

;; -- Parser Setup --

(defonce ^:private parser
  "Thread-safe parser instance configured with YAML front matter support."
  (let [extensions [(YamlFrontMatterExtension/create)]]
    (-> (Parser/builder)
        (.extensions extensions)
        (.build))))

;; -- Utility Functions --

(defn sha-256 [^String s]
  "Compute SHA-256 hex digest of a string."
  (let [digest (MessageDigest/getInstance "SHA-256")
        bytes (.digest digest (.getBytes s "UTF-8"))]
    (format "%064x" (java.math.BigInteger. 1 bytes))))

(defn file-content [path]
  "Read file content as string."
  (slurp path))

(defn file-modified [path]
  "Get file last-modified timestamp as ISO-8601 string."
  (let [file (io/file path)
        millis (.lastModified file)
        instant (java.time.Instant/ofEpochMilli millis)]
    (.toString instant)))

(defn file-word-count [text]
  "Count words in text (simple whitespace split)."
  (count (remove str/blank? (str/split text #"\s+"))))

;; -- Core Parsing --

(defn parse-markdown
  "Parse a markdown string, extracting YAML front matter and body.

   Args:
     markdown - markdown string with optional YAML front matter

   Returns:
     {:metadata {key [values...]}   ; raw YAML as Map<String, List<String>>
      :body \"...\"                  ; markdown body without front matter
      :has-front-matter? boolean}"
  [markdown]
  (let [document (.parse parser markdown)
        visitor (YamlFrontMatterVisitor.)]
    (.accept document visitor)
    (let [raw-metadata (.getData visitor)
          ;; Convert Java Map<String, List<String>> to Clojure map
          metadata (into {}
                         (map (fn [[k v]]
                                [(keyword k) (if (= 1 (count v))
                                               (first v)
                                               (vec v))])
                              raw-metadata))
          ;; Render body: walk AST to get markdown text without front matter
          body (-> document
                   .getFirstChild
                   ;; Skip YamlFrontMatterBlock nodes, collect rest
                   (loop [node document
                          body-parts []]
                     (if (nil? node)
                       (str/join "\n" body-parts)
                       (if (instance? org.commonmark.ext.front.matter.YamlFrontMatterBlock node)
                         (recur (.getNext node) body-parts)
                         (recur (.getNext node)
                                (conj body-parts
                                      (str (.getLiteral node)
                                           (when (seq (.getChildren node))
                                             (loop [child (.getFirstChild node)
                                                    parts []]
                                               (if (nil? child)
                                                 (str/join parts)
                                                 (recur (.getNext child)
                                                        (conj parts
                                                              (if (instance? org.commonmark.node.Text child)
                                                                (.getLiteral child)
                                                                (.getLiteral child)))))))))))))
          ;; Simpler body extraction: just render the document without front matter
          body (str/trim (render-body document))]
      {:metadata metadata
       :body body
       :has-front-matter? (seq raw-metadata)})))

(defn- render-body
  "Extract body text from parsed document, skipping YAML front matter blocks.
   Walks the AST and concatenates text content of non-front-matter nodes."
  [document]
  (let [sb (StringBuilder.)]
    (loop [node (.getFirstChild document)]
      (when node
        (if (instance? org.commonmark.ext.front.matter.YamlFrontMatterBlock node)
          (recur (.getNext node))
          (do
            ;; Collect text from this node and its children
            (collect-text node sb)
            (.append sb "\n")
            (recur (.getNext node))))))
    (str/trim (.toString sb))))

(defn- collect-text
  "Recursively collect text content from AST nodes into StringBuilder."
  [^org.commonmark.node.Node node ^StringBuilder sb]
  (cond
    (instance? org.commonmark.node.Text node)
    (.append sb (.getLiteral ^org.commonmark.node.Text node))

    (instance? org.commonmark.node.Paragraph node)
    (do (.append sb "\n")
        (doseq [child (node-children node)]
          (collect-text child sb))
        (.append sb "\n"))

    (instance? org.commonmark.node.Heading node)
    (do (.append sb "\n")
        (doseq [child (node-children node)]
          (collect-text child sb))
        (.append sb "\n"))

    (instance? org.commonmark.node.BulletList node)
    (doseq [child (node-children node)]
      (collect-text child sb))

    (instance? org.commonmark.node.ListItem node)
    (do (.append sb "- ")
        (doseq [child (node-children node)]
          (collect-text child sb))
        (.append sb "\n"))

    (instance? org.commonmark.node.BlockQuote node)
    (doseq [child (node-children node)]
      (collect-text child sb))

    (instance? org.commonmark.node.CodeBlock node)
    (do (.append sb "\n")
        (.append sb (.getLiteral ^org.commonmark.node.CodeBlock node))
        (.append sb "\n"))

    (instance? org.commonmark.node.FencedCodeBlock node)
    (do (.append sb "\n")
        (.append sb (.getLiteral ^org.commonmark.node.FencedCodeBlock node))
        (.append sb "\n"))

    ;; For any other node type, recurse into children
    :else
    (doseq [child (node-children node)]
      (collect-text child sb))))

(defn- node-children
  "Get lazy sequence of a node's children."
  [^org.commonmark.node.Node node]
  (->> (.getFirstChild node)
       (iterate #(.getNext ^org.commonmark.node.Node %))
       (take-while some?)))

;; -- Document Ingestion --

(defn ingest-file
  "Parse a markdown file, store document metadata, and extract facts from body.

   Args:
     ds   - next.jdbc datasource
     path - file path to markdown file
     opts - :skip-fact-extraction? (boolean)

   Returns:
     {:document {...}
      :ingestion {...}
      :facts-stored int
      :unknown-verbs set}"
  [ds path & {:keys [skip-fact-extraction?]}]
  (let [content (file-content path)
        hash (sha-256 content)
        ;; Check if already ingested (same hash = unchanged)
        existing (first (sql/query ds
                      ["SELECT id, content_hash FROM documents WHERE path = ?" path]))]
    (if (and existing (= (:content_hash existing) hash))
      {:status :unchanged :path path :hash hash}
      (let [{:keys [metadata body has-front-matter?]} (parse-markdown content)
            modified (file-modified path)
            wc (file-word-count body)
            ;; Store/update document record
            doc-row (cond-> {:path path
                             :content_hash hash
                             :modified_date modified
                             :metadata (pr-str metadata)
                             :body body
                             :word_count wc}
                      (:title metadata) (assoc :title (:title metadata))
                      (:author metadata) (assoc :author (:author metadata))
                      (:date metadata) (assoc :created_date (:date metadata)))
            doc-result (if existing
                         (sql/update! ds :documents doc-row {:id (:id existing)})
                         (sql/insert! ds :documents doc-row))
            ;; Extract facts from body (sentence by sentence)
            ingestion-result (if skip-fact-extraction?
                               {:facts-stored 0 :unknown-verbs #{}}
                               (let [sentences (nlp/split-sentences body)
                                     results (map #(ingest/ingest-text ds %
                                                        :source (or (:title metadata) path))
                                                  sentences)]
                                 {:facts-stored (reduce + (map #(count (:stored %)) results))
                                  :unknown-verbs (into #{} (mapcat :unknown-verbs results))}))]
        {:status (if existing :updated :created)
         :document (assoc doc-row :id (:id doc-result) :has-front-matter? has-front-matter?)
         :ingestion ingestion-result
         :facts-stored (:facts-stored ingestion-result)
         :unknown-verbs (:unknown-verbs ingestion-result)}))))

(defn ingest-directory
  "Recursively ingest all markdown files in a directory.

   Args:
     ds  - next.jdbc datasource
     dir - directory path
     opts - :recursive?, :skip-fact-extraction?

   Returns:
     {:total int :created int :updated int :unchanged int :facts-stored int}"
  [ds dir & {:keys [recursive? skip-fact-extraction?] :or {recursive? true}}]
  (let [exts #{".md" ".markdown" ".mdown"}
        files (if recursive?
                (file-seq (io/file dir))
                [(.listFiles (io/file dir))])
        md-files (filter #(exts (str/lower-case (.getName %))) files)
        results (map #(ingest-file ds (.getAbsolutePath %)
                                   :skip-fact-extraction? skip-fact-extraction?)
                     md-files)]
    {:total (count results)
     :created (count (filter #(= :created (:status %)) results))
     :updated (count (filter #(= :updated (:status %)) results))
     :unchanged (count (filter #(= :unchanged (:status %)) results))
     :facts-stored (reduce + (map :facts-stored 0 results))}))

(defn list-documents
  "List all ingested documents."
  [ds]
  (sql/query ds ["SELECT id, path, title, author, word_count, ingested_at, modified_date
                   FROM documents ORDER BY ingested_at DESC"]))

(defn get-document
  "Get a single document by ID or path."
  [ds id-or-path]
  (first (sql/query ds
               ["SELECT * FROM documents WHERE id = ? OR path = ?"
                id-or-path id-or-path])))

(defn reingest-changed
  "Re-ingest documents whose file content has changed (hash mismatch).

   Returns:
     {:reingested int :unchanged int}"
  [ds]
  (let [docs (sql/query ds ["SELECT id, path, content_hash FROM documents"])
        results (map (fn [{:keys [id path content-hash]}]
                       (let [current-hash (sha-256 (file-content path))]
                         (if (= content-hash current-hash)
                           :unchanged
                           (do (ingest-file ds path)
                               :reingested))))
                     docs)]
    {:reingested (count (filter #{:reingested} results))
     :unchanged (count (filter #{:unchanged} results))}))
```

### 9. `rwe.commands` - CLI Interface (cli-matic)

---

## How It Works End-to-End

### Text Ingestion

```
1. User runs: ./rwe ingest "Clojure was created by Rich Hickey."
2. NLP extracts: subject="Clojure", verb="created", object="Rich Hickey"
3. relations/normalize-relation looks up "created" -> finds alias -> returns "created_by"
4. facts/add-fact stores {:subject "Clojure" :relation "created_by" :object "Rich Hickey"}
5. If verb was unknown (e.g. "authored"), it's returned as :unknown-verb for review
```

### Markdown File Ingestion

```
1. User runs: ./rwe markdown ingest docs/knowledge-base-design.md
2. commonmark parses the file, YamlFrontMatterVisitor extracts metadata
3. Metadata stored in documents table: {:title "...", :author "...", ...}
4. Body text split into sentences, each run through NLP pipeline
5. Extracted facts stored with source=document path
6. File hash stored; re-ingestion skips unchanged files
```

### Alias Management

```
6. User runs: ./rwe alias add "authored" --relation created_by
7. New alias stored in relation_aliases table

8. Next time "authored" is seen (in text or markdown), it normalizes to "created_by" automatically
```

### Contradiction Detection

```
9. User runs: ./rwe contradictions
10. rwe.logic/find-contradictions-logic loads facts, runs core.logic to find conflicts
```

### LLM-Assisted Suggestions

```
11. User runs: ./rwe relations suggestions --llm
12. Unknown verbs sent to LLM, suggestions stored with confidence 0.6 for human review
```

---

## CLI Commands

```bash
# Fact operations
./rwe ingest "Clojure was created by Rich Hickey in 2007."
./rwe validate "Clojure was founded by James Gosling."
./rwe query "Clojure"
./rwe search "programming language"
./rwe contradictions

# Markdown document operations
./rwe markdown ingest docs/knowledge-base-design.md
./rwe markdown ingest-dir docs/ --recursive
./rwe markdown list
./rwe markdown show 1                    # show document by ID
./rwe markdown reingest                  # re-ingest changed files
./rwe markdown ingest docs/design.md --skip-facts  # metadata only, no NLP

# Relation registry (dynamic, no file editing)
./rwe relation add created_by --description "Who created something" --category origin
./rwe relation list
./rwe relation merge founded_by created_by

# Alias management
./rwe alias add "authored" --relation created_by --source llm --confidence 0.7
./rwe alias list created_by
./rwe alias list-all

# Suggestions
./rwe relations suggestions           # show unmapped verbs from recent ingestion
./rwe relations suggestions --llm     # send to LLM for mapping suggestions

# Exclusive pairs
./rwe exclusive add is_a is_not_a --reason "Cannot both be and not be"
./rwe exclusive list

# Export
./rwe export --format edn --output facts.edn
./rwe export --format csv --output facts.csv
```

---

## Phase-by-Phase Implementation

### Phase 1: SQLite Storage Layer
- [ ] Add `next.jdbc` and `sqlite-jdbc` to deps.edn
- [ ] `rwe.db` - connection, table creation, lifecycle
- [ ] `rwe.seed` - bootstrap default relations, sources, exclusive pairs
- [ ] Verify: database file created, tables exist, seed data loaded

### Phase 2: Dynamic Relation Registry
- [ ] `rwe.relations` - add-relation, add-alias, normalize-relation
- [ ] `rwe.relations` - merge-relations, list-relations, list-aliases
- [ ] `rwe.relations` - suggest-new-relations, add-exclusive-pair
- [ ] Verify: alias lookup works, fallback normalization works, merge retargets facts

### Phase 3: Fact Operations
- [ ] `rwe.facts` - add-fact (with normalization), query-facts, search-facts
- [ ] `rwe.facts` - find-contradictions (SQL-based), delete-fact, update-fact-trust
- [ ] Verify: facts stored correctly, queries return expected results, FTS works

### Phase 4: core.logic Reasoning
- [ ] `rwe.logic` - facts->logic-db, exclusive-pairs->logic
- [ ] `rwe.logic` - find-contradictions-logic, find-exclusive-contradictions-logic
- [ ] `rwe.logic` - infer-transitive, resolve-contradiction
- [ ] Verify: logic finds same contradictions as SQL, transitive inference works

### Phase 5: Ingestion Pipeline
- [ ] `rwe.ingest` - ingest-text, ingest-batch
- [ ] Enhance `rwe.nlp-logic` for better SVO extraction, multi-sentence
- [ ] Track unknown verbs during ingestion
- [ ] Verify: end-to-end ingestion with relation normalization

### Phase 6: Markdown Parser (commonmark-java)
- [ ] `rwe.markdown` - parse-markdown (YAML front matter + body extraction)
- [ ] `rwe.markdown` - ingest-file, ingest-directory, list-documents
- [ ] `rwe.markdown` - content hashing for change detection (skip unchanged)
- [ ] `rwe.db` - add documents table to schema
- [ ] Verify: YAML metadata extracted correctly, body text clean, facts extracted from markdown body

### Phase 7: Validation Engine
- [ ] `rwe.validate` - validate-claim, validate-text
- [ ] Direct match, contradiction, unknown classification
- [ ] Confidence-based evidence weighting
- [ ] Verify: correct classification of confirmed/contradicted/unknown claims

### Phase 8: CLI Interface
- [ ] `rwe.commands` - cli-matic command definitions
- [ ] All commands wired to underlying functions
- [ ] Pretty-printed output with status indicators
- [ ] Verify: all CLI commands work as documented

### Phase 9: LLM Integration (Optional)
- [ ] LLM-assisted alias suggestions from unknown verbs
- [ ] LLM claim extraction for batch validation
- [ ] Human-in-the-loop review queue for low-confidence mappings
- [ ] Verify: LLM suggestions stored with appropriate confidence

---

## Dependencies

### Already Present (no changes needed)
```clojure
org.commonmark/commonmark {:mvn/version "0.27.1"}
org.commonmark/commonmark-ext-yaml-front-matter {:mvn/version "0.27.1"}
org.clojure/core.logic {:mvn/version "1.1.1"}
clojure-opennlp/clojure-opennlp {:mvn/version "0.5.0"}
cli-matic/cli-matic {:mvn/version "0.5.4"}
```

### To Add
```clojure
seancorfield/next.jdbc {:mvn/version "1.3.989"}
org.xerial/sqlite-jdbc {:mvn/version "3.50.3.0"}
cheshire/cheshire {:mvn/version "5.13.0"}
```

---

## Key Design Decisions

| Decision | Rationale |
|----------|-----------|
| SQLite over Datalevin | Easier interoperability with other systems, familiar SQL, FTS5 built-in, zero-config single file |
| core.logic for reasoning | Declarative contradiction detection, transitive inference, pattern matching over fact sets |
| Relations as DB entities | Dynamic CRUD, provenance tracking, no file edits required |
| Aliases with confidence | LLM suggestions stored but flagged for review (low confidence) |
| Merge over delete | Preserve history, retarget facts, soft-deprecate old relations |
| Exclusive pairs in DB | Contradiction rules are themselves knowledge, queryable and editable |
| Fallback normalization | System works even with zero registered relations (snake_case fallback) |
| FTS5 for search | Built-in full-text search, no external dependencies |
| commonmark-java for markdown | Already in deps.edn, fast, spec-compliant, YAML front matter extension built-in |
| Content hashing for docs | Skip re-ingestion of unchanged files, efficient directory scans |
| Facts linked to source doc | Provenance tracking - every fact traces back to its source document or text input |

---

## Risks & Mitigations

| Risk | Impact | Mitigation |
|------|--------|------------|
| NLP parsing errors | High | Manual review workflow, confidence thresholds, unknown verb tracking |
| Relation normalization gaps | Medium | Dynamic alias registry, fallback to raw verbs, LLM-assisted suggestions |
| Contradiction explosion | Medium | Trust scores, manual resolution workflow, confidence-based auto-resolution |
| Scale limitations | Low | SQLite handles millions of rows; core.logic operates on filtered subsets |
| Context loss | High | Mandatory context field, disambiguation prompts, temporal validity |
| SQL injection | Low | Parameterized queries via next.jdbc, no string interpolation |
