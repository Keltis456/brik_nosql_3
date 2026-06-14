// =====================================================================
// part2_load.cypher  -  Schema constraints/indexes + batched data load
// =====================================================================
// Run order: top to bottom. In Neo4j Browser, run each statement (the ones
// ending with ';'). In cypher-shell:  cat part2_load.cypher | cypher-shell -u neo4j -p <pwd>
//
// CSVs are mounted at /import inside the container, referenced as file:///<name>.csv.
//
// AURA (cloud) NOTE: on Neo4j Aura there is no mounted /import folder, so replace
// 'file:///<name>.csv' with a public HTTPS URL to the CSV, e.g.
//   LOAD CSV WITH HEADERS FROM 'https://.../ratings.csv' AS row ...
// The free Aura tier caps nodes (~200k). If the RATED load is too heavy, cap it
// to the first 200,000 rows by adding "WITH row LIMIT 200000" right after the
// LOAD CSV ... AS row line in STEP 6 (or pre-trim ratings.dat before convert.py).
//
// Graph model:
//   (:User {userId, gender, age, occupation, zip})
//   (:Movie {movieId, title, year})
//   (:Genre {name})
//   (:User)-[:RATED {rating, timestamp}]->(:Movie)
//   (:Movie)-[:IN_GENRE]->(:Genre)
// =====================================================================


// ---------------------------------------------------------------------
// STEP 1. Constraints (uniqueness) - these also create backing indexes,
// so node lookups by id/name during the load are O(log n), not full scans.
// ---------------------------------------------------------------------
CREATE CONSTRAINT user_id  IF NOT EXISTS FOR (u:User)  REQUIRE u.userId  IS UNIQUE;
CREATE CONSTRAINT movie_id IF NOT EXISTS FOR (m:Movie) REQUIRE m.movieId IS UNIQUE;
CREATE CONSTRAINT genre_name IF NOT EXISTS FOR (g:Genre) REQUIRE g.name  IS UNIQUE;


// ---------------------------------------------------------------------
// STEP 2. Secondary indexes for common query filters (year range, etc.).
// (userId/movieId/genre.name already indexed by the constraints above.)
// ---------------------------------------------------------------------
CREATE INDEX movie_year IF NOT EXISTS FOR (m:Movie) ON (m.year);
CREATE INDEX movie_title IF NOT EXISTS FOR (m:Movie) ON (m.title);


// ---------------------------------------------------------------------
// STEP 3. Load Movie nodes (cast year to integer; keep raw genres for step 5).
// Movies are few (~3.9k) so a single LOAD CSV pass is fine.
// ---------------------------------------------------------------------
LOAD CSV WITH HEADERS FROM 'file:///movies.csv' AS row
MERGE (m:Movie {movieId: toInteger(row.movieId)})
SET m.title = row.title,
    m.year  = CASE WHEN row.year IS NULL OR row.year = '' THEN null
                   ELSE toInteger(row.year) END;


// ---------------------------------------------------------------------
// STEP 4. Load User nodes (~6k). age & occupation are MovieLens code values.
// ---------------------------------------------------------------------
LOAD CSV WITH HEADERS FROM 'file:///users.csv' AS row
MERGE (u:User {userId: toInteger(row.userId)})
SET u.gender     = row.gender,
    u.age        = toInteger(row.age),
    u.occupation = toInteger(row.occupation),
    u.zip        = row.zip;


// ---------------------------------------------------------------------
// STEP 5. Genres as first-class nodes + (:Movie)-[:IN_GENRE]->(:Genre).
// Split the pipe-separated genres string into rows, MERGE each Genre once,
// and connect it to the movie. Modeling genres as NODES (not a property)
// lets us traverse "movies that share a genre" cheaply (see part3 Q5).
// Batched with CALL { ... } IN TRANSACTIONS so big loads don't blow the heap.
// ---------------------------------------------------------------------
LOAD CSV WITH HEADERS FROM 'file:///movies.csv' AS row
CALL {
  WITH row
  MATCH (m:Movie {movieId: toInteger(row.movieId)})
  WITH m, split(coalesce(row.genres, ''), '|') AS genres
  UNWIND genres AS genreName
  WITH m, trim(genreName) AS genreName
  WHERE genreName <> '' AND genreName <> '(no genres listed)'
  MERGE (g:Genre {name: genreName})
  MERGE (m)-[:IN_GENRE]->(g)
} IN TRANSACTIONS OF 500 ROWS;


// ---------------------------------------------------------------------
// STEP 6. Load RATED relationships (1,000,209 rows in the full dataset).
// This is the heavy step, so use apoc.periodic.iterate for parallel-safe
// batching with automatic commits. parallel:false because many ratings
// touch the same hot Movie nodes (locking).
//
//  -> If you don't have APOC, use the CALL { ... } IN TRANSACTIONS variant
//     shown commented-out at the bottom of this file.
// ---------------------------------------------------------------------
CALL apoc.periodic.iterate(
  "LOAD CSV WITH HEADERS FROM 'file:///ratings.csv' AS row RETURN row",
  "MATCH (u:User  {userId:  toInteger(row.userId)})
   MATCH (m:Movie {movieId: toInteger(row.movieId)})
   MERGE (u)-[r:RATED]->(m)
   SET r.rating    = toInteger(row.rating),
       r.timestamp = toInteger(row.timestamp)",
  {batchSize: 10000, parallel: false}
);


// ---------------------------------------------------------------------
// STEP 7. Sanity checks - node/relationship counts after the load.
// ---------------------------------------------------------------------
MATCH (u:User)  RETURN 'users'  AS label, count(u) AS cnt
UNION ALL
MATCH (m:Movie) RETURN 'movies' AS label, count(m) AS cnt
UNION ALL
MATCH (g:Genre) RETURN 'genres' AS label, count(g) AS cnt
UNION ALL
MATCH (:User)-[r:RATED]->(:Movie)    RETURN 'rated'    AS label, count(r) AS cnt
UNION ALL
MATCH (:Movie)-[r:IN_GENRE]->(:Genre) RETURN 'in_genre' AS label, count(r) AS cnt;


// ---------------------------------------------------------------------
// ALTERNATIVE for STEP 6 without APOC (native batched transactions):
// ---------------------------------------------------------------------
// LOAD CSV WITH HEADERS FROM 'file:///ratings.csv' AS row
// CALL {
//   WITH row
//   MATCH (u:User  {userId:  toInteger(row.userId)})
//   MATCH (m:Movie {movieId: toInteger(row.movieId)})
//   MERGE (u)-[r:RATED]->(m)
//   SET r.rating = toInteger(row.rating), r.timestamp = toInteger(row.timestamp)
// } IN TRANSACTIONS OF 10000 ROWS;
