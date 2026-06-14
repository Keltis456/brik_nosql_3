// =====================================================================
// part3.cypher  -  6 queries of increasing complexity
// =====================================================================
// Run each query independently. They assume the schema from part2_load.cypher.
// =====================================================================


// ---------------------------------------------------------------------
// QUERY 1 (simple filter).
// Question: Which Sci-Fi movies were released in 1995, ordered by title?
// A single label scan + one-hop traversal to the Genre node.
// ---------------------------------------------------------------------
MATCH (m:Movie)-[:IN_GENRE]->(:Genre {name: 'Sci-Fi'})
WHERE m.year = 1995
RETURN m.movieId AS movieId, m.title AS title, m.year AS year
ORDER BY m.title;


// ---------------------------------------------------------------------
// QUERY 2 (aggregation).
// Question: What are the top 10 highest-rated movies that have at least
// 3 ratings? (avg rating + count). Filtering by a minimum count avoids
// the classic "one 5-star rating = #1" bias.
// On the full dataset raise the threshold to e.g. 100 ratings.
// ---------------------------------------------------------------------
MATCH (u:User)-[r:RATED]->(m:Movie)
WITH m, avg(r.rating) AS avgRating, count(r) AS numRatings
WHERE numRatings >= 3
RETURN m.title AS title,
       round(avgRating, 2) AS avgRating,
       numRatings
ORDER BY avgRating DESC, numRatings DESC
LIMIT 10;


// ---------------------------------------------------------------------
// QUERY 3 (user profile).
// Question: What did user 1 rate, and what is their favourite genre?
// Returns the rated movies, plus an aggregated genre profile for the user.
// ---------------------------------------------------------------------
// 3a - the user's rated movies (their history)
MATCH (u:User {userId: 1})-[r:RATED]->(m:Movie)
RETURN m.title AS title, r.rating AS rating
ORDER BY r.rating DESC, m.title;

// 3b - the user's genre affinity profile (avg rating + count per genre)
MATCH (u:User {userId: 1})-[r:RATED]->(m:Movie)-[:IN_GENRE]->(g:Genre)
RETURN g.name AS genre,
       count(*) AS moviesRated,
       round(avg(r.rating), 2) AS avgRating
ORDER BY avgRating DESC, moviesRated DESC;


// ---------------------------------------------------------------------
// QUERY 4 (genre affinity for a user / most-rated movies in a genre).
// Question: For the genres user 1 rates highly (avg >= 4), what are the
// most-rated movies in those genres that the user has NOT seen yet?
// This blends the user's genre profile (Q3b) with catalogue popularity,
// a content-based shortlist that still respects what the community watches.
// ---------------------------------------------------------------------
// Step A: find the user's top genres (avg rating >= 4).
MATCH (me:User {userId: 1})-[r:RATED]->(:Movie)-[:IN_GENRE]->(g:Genre)
WITH me, g, avg(r.rating) AS affinity
WHERE affinity >= 4
// Step B: candidate movies in those genres the user hasn't seen.
MATCH (rec:Movie)-[:IN_GENRE]->(g)
WHERE NOT EXISTS { (me)-[:RATED]->(rec) }
// Step C: rank candidates by how many of the user's favourite genres they
// match and by how many people in the community rated them.
OPTIONAL MATCH (rec)<-[cr:RATED]-(:User)
WITH rec,
     collect(DISTINCT g.name) AS matchedGenres,
     count(cr)                AS communityRatings,
     avg(cr.rating)           AS communityAvg
RETURN rec.title AS recommendation,
       matchedGenres,
       communityRatings,
       round(coalesce(communityAvg, 0), 2) AS communityAvg
ORDER BY size(matchedGenres) DESC, communityRatings DESC, communityAvg DESC
LIMIT 10;


// ---------------------------------------------------------------------
// QUERY 5 (collaborative filtering - "users with similar tastes also watched").
// Question: Recommend movies to user 1 based on what like-minded users
// rated highly. Pattern: I like X (>=4) -> other users who also liked X
// (so they share my taste) -> other movies THEY liked (>=4) that I have
// NOT rated yet. Classic 2-hop user-based collaborative filtering, ranked
// by how many similar users endorse each candidate.
// ---------------------------------------------------------------------
MATCH (me:User {userId: 1})-[r1:RATED]->(shared:Movie)<-[r2:RATED]-(other:User)
WHERE r1.rating >= 4 AND r2.rating >= 4 AND other <> me
WITH me, other, count(DISTINCT shared) AS tasteOverlap
WHERE tasteOverlap >= 1                      // keep users who share liked movies
MATCH (other)-[r3:RATED]->(rec:Movie)
WHERE r3.rating >= 4
  AND NOT EXISTS { (me)-[:RATED]->(rec) }     // exclude already-seen movies
RETURN rec.title AS recommendation,
       count(DISTINCT other)     AS endorsedByPeers,   // how many similar users liked it
       round(avg(r3.rating), 2)  AS avgPeerRating
ORDER BY endorsedByPeers DESC, avgPeerRating DESC
LIMIT 10;


// ---------------------------------------------------------------------
// QUERY 6 (path finding - shortest chain between two USERS).
// Question: What is the shortest connection chain between user 1 and
// user 2 through commonly-rated movies? A length-2 path means they both
// rated the same movie; a longer path means they are linked through a
// chain of shared movies and intermediate users. shortestPath finds the
// bridge over the RATED edges (direction-agnostic, capped at 6 hops).
// ---------------------------------------------------------------------
MATCH (a:User {userId: 1}), (b:User {userId: 2})
MATCH p = shortestPath((a)-[:RATED*..6]-(b))
RETURN [n IN nodes(p) |
          CASE WHEN n:User  THEN 'User '  + n.userId
               WHEN n:Movie THEN 'Movie "' + n.title + '"'
               ELSE 'Genre ' + n.name END] AS connectionPath,
       length(p) AS hops;

// Variant: shortest path between two MOVIES (how a recommendation jumps
// from one film to another via shared raters).
MATCH (m1:Movie {title: 'Toy Story'}), (m2:Movie {title: 'Pulp Fiction'})
MATCH p = shortestPath((m1)-[:RATED*..6]-(m2))
RETURN [n IN nodes(p) |
          CASE WHEN n:User THEN 'User ' + n.userId
               ELSE n.title END] AS connectionPath,
       length(p) AS hops;
