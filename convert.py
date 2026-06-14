#!/usr/bin/env python3
"""Convert MovieLens 1M ``.dat`` files into clean CSVs for Neo4j ``LOAD CSV``.

Dataset: MovieLens 1M (GroupLens Research)
Download: https://files.grouplens.org/datasets/movielens/ml-1m.zip

After unzipping you get a folder ``ml-1m/`` with three files, all using the
``::`` field delimiter and Latin-1 (ISO-8859-1) encoding:

    movies.dat   MovieID::Title (year)::Genre1|Genre2|...
    users.dat    UserID::Gender::Age::Occupation::Zip-code
    ratings.dat  UserID::MovieID::Rating::Timestamp

This script:
    * parses the ``::`` delimiter and Latin-1 encoding,
    * splits the trailing ``(year)`` out of each movie title into its own
      ``year`` column (genres are LEFT pipe-separated so Cypher can split them),
    * writes UTF-8 CSVs with headers into ``./import/``.

It is pure-Python (standard library only; no pandas required).

Usage:
    python convert.py                         # reads ./ml-1m, writes ./import
    python convert.py --src ./ml-1m --out ./import
    python convert.py --samples-only          # only (re)write the tiny sample CSVs

NOTE: This repository already ships small SAMPLE CSVs in ./import so the load
queries can be tried immediately without downloading 1M ratings. Running this
script against the real ml-1m/ folder OVERWRITES them with the full dataset.
"""

import argparse
import csv
import os
import re
import sys

# Trailing "(YYYY)" at the end of a MovieLens title, e.g. "Toy Story (1995)".
YEAR_RE = re.compile(r"^(.*?)\s*\((\d{4})\)\s*$")


def parse_dat_line(line):
    """Split one ``::``-delimited line, stripping the trailing newline."""
    return line.rstrip("\n").rstrip("\r").split("::")


def split_title_year(raw_title):
    """Return ``(title, year)`` extracting a trailing ``(YYYY)`` if present."""
    match = YEAR_RE.match(raw_title)
    if match:
        return match.group(1).strip(), match.group(2)
    return raw_title.strip(), ""


def convert_movies(src_dir, out_dir):
    """movies.dat -> movies.csv with columns: movieId,title,year,genres."""
    src = os.path.join(src_dir, "movies.dat")
    dst = os.path.join(out_dir, "movies.csv")
    with open(src, "r", encoding="latin-1") as fin, \
            open(dst, "w", encoding="utf-8", newline="\n") as fout:
        writer = csv.writer(fout, lineterminator="\n")
        writer.writerow(["movieId", "title", "year", "genres"])
        n = 0
        for line in fin:
            if not line.strip():
                continue
            movie_id, raw_title, genres = parse_dat_line(line)
            title, year = split_title_year(raw_title)
            # genres stay pipe-separated, e.g. "Animation|Children's|Comedy"
            writer.writerow([movie_id, title, year, genres])
            n += 1
    print(f"  movies.csv:  {n} rows -> {dst}")


def convert_users(src_dir, out_dir):
    """users.dat -> users.csv with columns: userId,gender,age,occupation,zip."""
    src = os.path.join(src_dir, "users.dat")
    dst = os.path.join(out_dir, "users.csv")
    with open(src, "r", encoding="latin-1") as fin, \
            open(dst, "w", encoding="utf-8", newline="\n") as fout:
        writer = csv.writer(fout, lineterminator="\n")
        writer.writerow(["userId", "gender", "age", "occupation", "zip"])
        n = 0
        for line in fin:
            if not line.strip():
                continue
            user_id, gender, age, occupation, zip_code = parse_dat_line(line)
            writer.writerow([user_id, gender, age, occupation, zip_code])
            n += 1
    print(f"  users.csv:   {n} rows -> {dst}")


def convert_ratings(src_dir, out_dir):
    """ratings.dat -> ratings.csv with columns: userId,movieId,rating,timestamp."""
    src = os.path.join(src_dir, "ratings.dat")
    dst = os.path.join(out_dir, "ratings.csv")
    with open(src, "r", encoding="latin-1") as fin, \
            open(dst, "w", encoding="utf-8", newline="\n") as fout:
        writer = csv.writer(fout, lineterminator="\n")
        writer.writerow(["userId", "movieId", "rating", "timestamp"])
        n = 0
        for line in fin:
            if not line.strip():
                continue
            user_id, movie_id, rating, timestamp = parse_dat_line(line)
            writer.writerow([user_id, movie_id, rating, timestamp])
            n += 1
    print(f"  ratings.csv: {n} rows -> {dst}")


# --------------------------------------------------------------------------- #
# Sample data (self-contained demo so the repo works without downloading 1M)  #
# --------------------------------------------------------------------------- #

SAMPLE_MOVIES = [
    # movieId, title, year, genres  (real MovieLens IDs/titles)
    ("1", "Toy Story", "1995", "Animation|Children's|Comedy"),
    ("2", "Jumanji", "1995", "Adventure|Children's|Fantasy"),
    ("6", "Heat", "1995", "Action|Crime|Thriller"),
    ("16", "Casino", "1995", "Drama|Thriller"),
    ("32", "Twelve Monkeys", "1995", "Drama|Sci-Fi"),
    ("50", "Usual Suspects, The", "1995", "Crime|Thriller"),
    ("110", "Braveheart", "1995", "Action|Drama|War"),
    ("260", "Star Wars: Episode IV - A New Hope", "1977", "Action|Adventure|Fantasy|Sci-Fi"),
    ("296", "Pulp Fiction", "1994", "Crime|Drama"),
    ("318", "Shawshank Redemption, The", "1994", "Drama"),
    ("356", "Forrest Gump", "1994", "Comedy|Romance|War"),
    ("480", "Jurassic Park", "1993", "Action|Adventure|Sci-Fi"),
    ("589", "Terminator 2: Judgment Day", "1991", "Action|Sci-Fi|Thriller"),
    ("1196", "Star Wars: Episode V - The Empire Strikes Back", "1980", "Action|Adventure|Drama|Sci-Fi|War"),
    ("2858", "American Beauty", "1999", "Comedy|Drama"),
]

SAMPLE_USERS = [
    # userId, gender, age, occupation, zip
    ("1", "F", "1", "10", "48067"),
    ("2", "M", "56", "16", "70072"),
    ("3", "M", "25", "15", "55117"),
    ("4", "M", "45", "7", "02460"),
    ("5", "M", "25", "20", "55455"),
    ("6", "F", "50", "9", "55117"),
    ("7", "M", "35", "1", "06810"),
    ("8", "M", "25", "12", "11413"),
    ("9", "M", "25", "17", "61614"),
    ("10", "F", "35", "1", "95370"),
]

# Hand-built ratings so the recommendation queries return meaningful results.
# Format: (userId, movieId, rating, timestamp)
SAMPLE_RATINGS = [
    # User 1 - likes family / sci-fi
    ("1", "1", "5", "978300760"), ("1", "2", "4", "978300103"),
    ("1", "260", "5", "978300055"), ("1", "1196", "5", "978824291"),
    ("1", "480", "4", "978301968"), ("1", "318", "5", "978302021"),
    # User 2 - action / crime fan
    ("2", "6", "5", "978298000"), ("2", "16", "4", "978298199"),
    ("2", "50", "5", "978298147"), ("2", "296", "5", "978298300"),
    ("2", "110", "5", "978299000"), ("2", "589", "4", "978299100"),
    # User 3 - broad taste, overlaps with 1 and 2
    ("3", "260", "5", "978297000"), ("3", "1196", "4", "978297100"),
    ("3", "296", "5", "978297200"), ("3", "318", "5", "978297300"),
    ("3", "356", "4", "978297400"), ("3", "2858", "5", "978297500"),
    # User 4 - sci-fi heavy
    ("4", "260", "5", "978294000"), ("4", "1196", "5", "978294100"),
    ("4", "32", "4", "978294200"), ("4", "480", "5", "978294300"),
    ("4", "589", "5", "978294400"),
    # User 5 - drama / crime
    ("5", "318", "5", "978245000"), ("5", "296", "5", "978245100"),
    ("5", "50", "4", "978245200"), ("5", "16", "3", "978245300"),
    ("5", "2858", "4", "978245400"),
    # User 6 - family / comedy
    ("6", "1", "4", "978237000"), ("6", "2", "5", "978237100"),
    ("6", "356", "5", "978237200"), ("6", "2858", "4", "978237300"),
    # User 7 - action
    ("7", "6", "4", "978235000"), ("7", "110", "5", "978235100"),
    ("7", "589", "5", "978235200"), ("7", "480", "4", "978235300"),
    # User 8 - sci-fi / thriller
    ("8", "260", "4", "978233000"), ("8", "32", "5", "978233100"),
    ("8", "589", "4", "978233200"), ("8", "50", "5", "978233300"),
    # User 9 - classics
    ("9", "318", "5", "978231000"), ("9", "296", "4", "978231100"),
    ("9", "1196", "5", "978231200"), ("9", "110", "4", "978231300"),
    # User 10 - family / drama
    ("10", "1", "5", "978230000"), ("10", "318", "4", "978230100"),
    ("10", "356", "5", "978230200"), ("10", "2", "4", "978230300"),
    ("10", "2858", "5", "978230400"),
]


def write_samples(out_dir):
    """Write the small self-contained sample CSVs into ``out_dir``."""
    with open(os.path.join(out_dir, "movies.csv"), "w", encoding="utf-8", newline="\n") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["movieId", "title", "year", "genres"])
        w.writerows(SAMPLE_MOVIES)
    with open(os.path.join(out_dir, "users.csv"), "w", encoding="utf-8", newline="\n") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["userId", "gender", "age", "occupation", "zip"])
        w.writerows(SAMPLE_USERS)
    with open(os.path.join(out_dir, "ratings.csv"), "w", encoding="utf-8", newline="\n") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["userId", "movieId", "rating", "timestamp"])
        w.writerows(SAMPLE_RATINGS)
    print(f"  Wrote sample CSVs ({len(SAMPLE_MOVIES)} movies, "
          f"{len(SAMPLE_USERS)} users, {len(SAMPLE_RATINGS)} ratings) -> {out_dir}")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--src", default="./ml-1m",
                        help="folder with movies.dat/users.dat/ratings.dat (default: ./ml-1m)")
    parser.add_argument("--out", default="./import",
                        help="output folder for CSVs (default: ./import)")
    parser.add_argument("--samples-only", action="store_true",
                        help="only (re)write the tiny sample CSVs and exit")
    args = parser.parse_args(argv)

    os.makedirs(args.out, exist_ok=True)

    if args.samples_only:
        print("Writing sample CSVs only:")
        write_samples(args.out)
        return 0

    required = ["movies.dat", "users.dat", "ratings.dat"]
    missing = [f for f in required if not os.path.isfile(os.path.join(args.src, f))]
    if missing:
        print(f"ERROR: {missing} not found in '{args.src}'.", file=sys.stderr)
        print("Download MovieLens 1M from "
              "https://files.grouplens.org/datasets/movielens/ml-1m.zip "
              "and unzip it, or run with --samples-only.", file=sys.stderr)
        return 1

    print(f"Converting MovieLens 1M from '{args.src}' -> '{args.out}':")
    convert_movies(args.src, args.out)
    convert_users(args.src, args.out)
    convert_ratings(args.src, args.out)
    print("Done.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
