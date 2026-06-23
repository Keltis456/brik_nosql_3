// =====================================================================
// part5_gds.cypher  -  Graph Data Science algorithms
//   PageRank (influence) · Louvain (communities) · Dijkstra (weighted path)
// =====================================================================
// Requires the Graph Data Science plugin (enabled in docker-compose.yml).
// GDS works on an in-memory PROJECTION of the stored graph, so we first
// project, then run algorithms, then drop the projection to free memory.
// =====================================================================


// ---------------------------------------------------------------------
// STEP 0. (Optional) clean up a previous projection of the same name.
// ---------------------------------------------------------------------
CALL gds.graph.drop('movieGraph', false) YIELD graphName;


// =====================================================================
// PART A - PageRank: which movies are the most "influential"?
// =====================================================================
// We project Users + Movies and the RATED relationship. On a bipartite
// user->movie graph, PageRank surfaces movies that attract ratings from
// many users (and from users who themselves rate a lot) - i.e. central,
// "anchor" titles that are safe, high-trust recommendations.
// ---------------------------------------------------------------------
CALL gds.graph.project(
  'movieGraph',
  ['User', 'Movie'],
  {
    RATED: {
      type: 'RATED',
      orientation: 'NATURAL',          // User -> Movie
      properties: 'rating'
    }
  }
) YIELD graphName, nodeCount, relationshipCount;

// Run PageRank and stream the top movies.
CALL gds.pageRank.stream('movieGraph', {maxIterations: 20, dampingFactor: 0.85})
YIELD nodeId, score
WITH gds.util.asNode(nodeId) AS n, score
WHERE n:Movie
RETURN n.title AS movie, round(score, 4) AS pageRank
ORDER BY pageRank DESC
LIMIT 10;
// INTERPRETATION: the top movies are the graph's "gravity wells" - widely
// and well-connected. They make strong default / cold-start recommendations
// and tend to coincide with the supernodes found in part4.


// =====================================================================
// PART B - Louvain: community detection on USERS (taste clusters).
// =====================================================================
// Communities need a MONOPARTITE graph. We project a USER<->USER similarity
// graph where two users are linked if they BOTH rated the same movie highly
// (rating >= 4); the edge weight is the number of such shared liked movies,
// i.e. how strongly their tastes overlap. Louvain on this graph groups users
// with similar tastes (e.g. action fans vs. art-house / prestige-drama lovers).
//
// PERFORMANCE WARNING: on the full 1M dataset this co-rating projection is the
// slow step (it pairs up users through every shared movie, which fans out on
// the blockbuster supernodes). If it is too slow or runs out of heap, REDUCE
// the sample (project only the first ~50,000 ratings / a subset of users) or
// RAISE the rating threshold (only co-likes with rating >= 5), or keep only
// strong edges (weight >= some minimum). The threshold also sharpens the
// communities by dropping weak, noisy overlaps.
// ---------------------------------------------------------------------
CALL gds.graph.drop('userSimGraph', false) YIELD graphName;

// MEMORY NOTE: the FULL co-rating projection materializes raters^2 rows per movie
// and OOMs on blockbusters ("transaction.total.max threshold reached" at ~1.4 GiB).
// To stay within the transaction memory limit we REDUCE the sample to the first USER_CAP users.
// Raise the 600 below if your heap allows; lower it if you still hit the limit.
// We emit BOTH directions (userId <> ) so Dijkstra in Part C can traverse, and
// keep only pairs sharing >= 2 liked movies (prunes noise and shrinks the graph).
CALL gds.graph.project.cypher(
  'userSimGraph',
  'MATCH (u:User) WHERE u.userId <= 600 RETURN id(u) AS id',
  'MATCH (u1:User)-[r1:RATED]->(m:Movie)<-[r2:RATED]-(u2:User)
   WHERE u1.userId <> u2.userId AND u1.userId <= 600 AND u2.userId <= 600
     AND r1.rating >= 4 AND r2.rating >= 4
   WITH id(u1) AS source, id(u2) AS target, count(m) AS weight
   WHERE weight >= 2
   RETURN source, target, weight'
) YIELD graphName, nodeCount, relationshipCount;

// Detect communities of users with similar tastes.
CALL gds.louvain.stream('userSimGraph', {relationshipWeightProperty: 'weight'})
YIELD nodeId, communityId
WITH gds.util.asNode(nodeId) AS u, communityId
RETURN communityId,
       count(*)                  AS size,
       collect(u.userId)[0..10]  AS sampleUsers
ORDER BY size DESC;
// INTERPRETATION: each community is a "taste cluster" of users. To check that
// the clusters are meaningful, profile each one by its dominant genres:
// for every community, aggregate the genres of the movies its members rate
// highly (see the helper query below) and confirm clusters map to intuitive
// groups (action/sci-fi fans, family-movie watchers, prestige-drama lovers).

// Helper: dominant genres per Louvain community (run AFTER writing communityId
// back to nodes with gds.louvain.write, or adapt to stream + collect). Example
// using a write-back property 'community':
//   CALL gds.louvain.write('userSimGraph',
//     {relationshipWeightProperty:'weight', writeProperty:'community'});
//   MATCH (u:User)-[r:RATED]->(:Movie)-[:IN_GENRE]->(g:Genre)
//   WHERE r.rating >= 4
//   RETURN u.community AS community, g.name AS genre, count(*) AS likes
//   ORDER BY community, likes DESC;


// =====================================================================
// PART C - Dijkstra: shortest WEIGHTED path between two USERS.
// =====================================================================
// On userSimGraph the edge weight = number of co-liked movies (higher = stronger
// taste overlap). Dijkstra minimises total COST, so a raw weight makes weak links
// look "cheap". For a true strength-based path we want strong overlaps to be
// cheap, so we project an INVERSE weight (1.0 / sharedLikes) as the cost. The
// resulting path is a chain of intermediate users bridging two people through
// progressively overlapping tastes, which is how "small-world" the social graph
// of raters is. We measure average path length to test the six-degrees idea.
// ---------------------------------------------------------------------
CALL gds.graph.drop('userCostGraph', false) YIELD graphName;

// Same capped, both-direction sample as Part B, but the edge cost is the INVERSE
// of shared liked movies (stronger overlap = cheaper hop).
CALL gds.graph.project.cypher(
  'userCostGraph',
  'MATCH (u:User) WHERE u.userId <= 600 RETURN id(u) AS id',
  'MATCH (u1:User)-[r1:RATED]->(m:Movie)<-[r2:RATED]-(u2:User)
   WHERE u1.userId <> u2.userId AND u1.userId <= 600 AND u2.userId <= 600
     AND r1.rating >= 4 AND r2.rating >= 4
   WITH id(u1) AS source, id(u2) AS target, count(m) AS shared
   WHERE shared >= 2
   RETURN source, target, 1.0 / shared AS cost'
) YIELD graphName, nodeCount, relationshipCount;

// Shortest weighted path between user 1 and user 2 (cost = 1/sharedLikes).
MATCH (src:User {userId: 1})
MATCH (dst:User {userId: 2})
CALL gds.shortestPath.dijkstra.stream('userCostGraph', {
  sourceNode: src,
  targetNode: dst,
  relationshipWeightProperty: 'cost'    // GDS treats this property as edge cost
})
YIELD index, totalCost, nodeIds, costs
RETURN index,
       [nodeId IN nodeIds | gds.util.asNode(nodeId).userId] AS userTrail,
       size(nodeIds) - 1 AS hops,
       round(totalCost, 4) AS totalCost;
// INTERPRETATION: the trail shows the closest taste-based connection between two
// people. Running Dijkstra (or allShortestPaths) over many user pairs and
// averaging the hop count tells us how "small-world" the dataset is: a low
// average path length (around 4-6) supports the six-degrees-of-separation idea.


// =====================================================================
// STEP 9. Cleanup - drop in-memory projections to free heap.
// =====================================================================
CALL gds.graph.drop('movieGraph', false)   YIELD graphName AS g1 RETURN g1;
CALL gds.graph.drop('userSimGraph', false)  YIELD graphName AS g2 RETURN g2;
CALL gds.graph.drop('userCostGraph', false) YIELD graphName AS g3 RETURN g3;
