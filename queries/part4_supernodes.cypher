// =====================================================================
// part4_supernodes.cypher  -  Detecting supernodes & their impact
// =====================================================================
// A "supernode" (dense node) is a node with a disproportionately high
// degree - in MovieLens, blockbuster movies rated by thousands of users,
// and the most active users who rated hundreds of movies.
// =====================================================================


// ---------------------------------------------------------------------
// QUERY 1. Top movies by incoming RATED degree (most-rated = hottest).
// In the full 1M dataset the leader ("American Beauty") has ~3,400 ratings.
// size((m)<-[:RATED]-()) reads the degree from the relationship store
// without expanding every edge, so it's cheap to compute.
// ---------------------------------------------------------------------
MATCH (m:Movie)
WITH m, size([(m)<-[:RATED]-() | 1]) AS ratingsCount
RETURN m.movieId AS movieId, m.title AS title, ratingsCount
ORDER BY ratingsCount DESC
LIMIT 10;


// ---------------------------------------------------------------------
// QUERY 2. Most active users by outgoing RATED degree.
// Every user rated >= 20 movies; the power users rated 1,000s.
// ---------------------------------------------------------------------
MATCH (u:User)
WITH u, size([(u)-[:RATED]->() | 1]) AS moviesRated
RETURN u.userId AS userId, moviesRated
ORDER BY moviesRated DESC
LIMIT 10;


// ---------------------------------------------------------------------
// QUERY 3. Degree distribution of movies - how skewed is the graph?
// Buckets the RATED in-degree to reveal the long tail (few supernodes,
// many low-degree nodes). This power-law shape is what makes naive
// 2-hop traversal explode on the hot nodes.
// ---------------------------------------------------------------------
MATCH (m:Movie)
WITH m, size([(m)<-[:RATED]-() | 1]) AS deg
WITH CASE
       WHEN deg = 0            THEN '0'
       WHEN deg < 10           THEN '1-9'
       WHEN deg < 100          THEN '10-99'
       WHEN deg < 1000         THEN '100-999'
       ELSE '1000+'
     END AS degreeBucket
RETURN degreeBucket, count(*) AS numMovies
ORDER BY degreeBucket;


// ---------------------------------------------------------------------
// QUERY 4. Genre supernodes - Genre nodes are the densest in the graph
// (e.g. "Drama" connects to ~1,600 movies). Shows why a query that does
// (g:Genre)<-[:IN_GENRE]-(m)<-[:RATED]-(u) on a popular genre can fan out
// to hundreds of thousands of paths.
// ---------------------------------------------------------------------
MATCH (g:Genre)
WITH g, size([(g)<-[:IN_GENRE]-() | 1]) AS movieCount
RETURN g.name AS genre, movieCount
ORDER BY movieCount DESC;


// =====================================================================
// COMMENTARY - Why supernodes hurt traversal performance
// =====================================================================
// 1. Fan-out / cartesian blow-up. A 2-hop pattern that passes through a
//    supernode multiplies cardinality: (me)-[:RATED]->(hotMovie)<-[:RATED]-(other)
//    on a movie with 3,400 raters expands into 3,400 'other' rows *per* such
//    movie, before any further filtering. Collaborative-filtering queries
//    (part3 Q4) are most exposed.
//
// 2. Lock contention on writes. During the load, MERGE-ing thousands of
//    RATED edges onto the same hot Movie serialises on that node's lock -
//    which is exactly why part2_load STEP 6 uses parallel:false.
//
// 3. Memory & page-cache pressure. Expanding a supernode pulls its entire
//    relationship chain into memory, evicting useful pages.
//
// MITIGATION STRATEGIES:
//   * Query shaping: filter EARLY (e.g. r.rating >= 4) so fewer edges of the
//     supernode are traversed; start traversal from the SELECTIVE side
//     (a specific user, not "all movies in Drama").
//   * Use DISTINCT / aggregation to collapse fan-out as soon as possible.
//   * Avoid accidental cartesian products (two disconnected MATCH patterns) -
//     check the query plan with EXPLAIN/PROFILE for "CartesianProduct".
//   * Cap variable-length paths ([:RATED*..6]) and prefer shortestPath over
//     enumerating all paths.
//   * Relationship-type / property indexes and the right relationship
//     DIRECTION let the engine read degree from the store instead of scanning.
//   * For very dense domains, "fan-out relief" modeling: split a supernode
//     into sub-nodes (e.g. per-year buckets), or precompute/materialise
//     aggregates (a SIMILAR edge between users) instead of recomputing 2-hops.
// =====================================================================
