#!/bin/sh
# Find a repository's property-based testing libraries, by language.
#
#   pbt-detect.sh [REPO-DIR]
#
# Scans dependency manifests (skipping vendored and build directories) and
# prints one tab-separated line per directory and language:
#   found    LANGUAGE  DIR  LIBRARIES        MANIFESTS
#   missing  LANGUAGE  DIR  SUGGESTED        MANIFESTS
# LIBRARIES is a comma-separated list. SUGGESTED is the library to propose
# installing; installing it is the user's decision. Needs find, grep, sed, awk,
# and sort. Go's standard testing/quick needs no manifest entry, so a Go
# module with no third-party library is "missing" even if it uses testing/quick.
set -eu

root=${1:-.}
cd "$root"

# uncomment FILE STYLE: print FILE without its comments, so a commented-out
# dependency never counts as installed. STYLE is the manifest's comment
# syntax: hash (#), slash (//), c (/* */ and //), dash (--), percent (%),
# xml (<!-- -->), or none.
uncomment() {
	case $2 in
	hash) sed -E 's/(^|[[:space:]])#.*//' "$1" ;;
	slash) sed -E 's#(^|[[:space:]])//.*##' "$1" ;;
	dash) sed -E 's/(^|[[:space:]])--.*//' "$1" ;;
	percent) sed -E 's/%.*//' "$1" ;;
	c) block "$1" '/*' '*/' ws | sed -E 's#(^|[[:space:]])//.*##' ;;
	xml) block "$1" '<!--' '-->' ;;
	*) cat "$1" ;;
	esac
}

# block FILE OPEN CLOSE [ws]: print FILE without OPEN...CLOSE spans, which may
# cross lines. With ws, OPEN counts only at a line start or after whitespace,
# so a glob such as "**/*.kt" never opens a comment.
block() {
	awk -v o="$2" -v c="$3" -v ws="${4:-}" '
		function opening(s,   i, j) {
			j = 0
			while ((i = index(s, o)) > 0) {
				if (!ws || j + i == 1 || substr(s, i - 1, 1) ~ /[[:space:]]/) return j + i
				j += i; s = substr(s, i + 1)
			}
			return 0
		}
		{
			line = $0; out = ""
			while (line != "") {
				if (inc) {
					i = index(line, c)
					if (!i) { line = ""; break }
					line = substr(line, i + length(c)); inc = 0
				} else {
					i = opening(line)
					if (!i) { out = out line; line = ""; break }
					out = out substr(line, 1, i - 1) " "; line = substr(line, i + length(o)); inc = 1
				}
			}
			print out
		}' "$1"
}

# check FILE LANGUAGE SUGGESTED STYLE NAME=PATTERN...  (patterns are grep -E, case-sensitive)
check() {
	file=$1 lang=$2 suggest=$3 style=$4
	shift 4
	libs=
	for pair in "$@"; do
		name=${pair%%=*}
		pat=${pair#*=}
		if uncomment "$file" "$style" | grep -Eq -- "$pat"; then
			libs="${libs:+$libs,}$name"
		fi
	done
	dir=$(dirname "$file")
	printf '%s\t%s\t%s\t%s\t%s\n' "$dir" "$lang" "$libs" "$suggest" "$file"
}

find . \( -name node_modules -o -name .git -o -name vendor -o -name target -o -name dist -o -name build \
	-o -name .venv -o -name venv -o -name _build -o -name deps -o -name .tox -o -name bin -o -name obj \) -prune \
	-o -type f \( -name package.json -o -name pyproject.toml -o -name 'requirements*.txt' -o -name setup.cfg \
	-o -name setup.py -o -name Pipfile -o -name Cargo.toml -o -name go.mod -o -name mix.exs -o -name Gemfile \
	-o -name pom.xml -o -name build.gradle -o -name build.gradle.kts -o -name build.sbt -o -name '*.cabal' \
	-o -name package.yaml -o -name '*.csproj' -o -name '*.fsproj' -o -name Package.swift -o -name rebar.config \
	-o -name composer.json \) -print |
	LC_ALL=C sort |
	while IFS= read -r f; do
		case $(basename "$f") in
		package.json)
			check "$f" javascript fast-check none \
				'fast-check="(fast-check|@fast-check/[a-z-]+)"[[:space:]]*:' \
				'jsverify="jsverify"[[:space:]]*:' ;;
		pyproject.toml | requirements*.txt | setup.cfg | setup.py | Pipfile)
			check "$f" python hypothesis hash \
				'hypothesis=^[[:space:]]*[Hh]ypothesis[[:space:]]*([<>=!~;@[]|$)|["'"'"'][Hh]ypothesis[[:space:]]*([<>=!~;@["'"'"']|$)' ;;
		Cargo.toml)
			check "$f" rust proptest hash \
				'proptest=^[[:space:]]*proptest[[:space:]]*(\.[[:space:]]*[A-Za-z_-]+[[:space:]]*)?=|^[[:space:]]*\[[^]]*\.proptest[[:space:]]*\]' \
				'quickcheck=^[[:space:]]*quickcheck[[:space:]]*(\.[[:space:]]*[A-Za-z_-]+[[:space:]]*)?=|^[[:space:]]*\[[^]]*\.quickcheck[[:space:]]*\]' ;;
		go.mod)
			check "$f" go pgregory.net/rapid slash \
				'rapid=pgregory\.net/rapid' \
				'gopter=github\.com/leanovate/gopter' ;;
		mix.exs)
			check "$f" elixir stream_data hash \
				'stream_data=:stream_data' \
				'propcheck=:propcheck' ;;
		Gemfile)
			check "$f" ruby prop_check hash \
				"prop_check=['\"]prop_check['\"]" \
				"rantly=['\"]rantly['\"]" ;;
		pom.xml | build.gradle)
			case $f in *.xml) style=xml ;; *) style=c ;; esac
			check "$f" java jqwik "$style" \
				'jqwik=jqwik' \
				'junit-quickcheck=junit-quickcheck' ;;
		build.gradle.kts)
			check "$f" kotlin-or-java 'kotest-property (Kotlin) or jqwik (Java)' c \
				'kotest-property=kotest-property' \
				'jqwik=jqwik' ;;
		build.sbt)
			check "$f" scala scalacheck c \
				'scalacheck=scalacheck' ;;
		*.cabal | package.yaml)
			case $f in *.cabal) style=dash ;; *) style=hash ;; esac
			check "$f" haskell QuickCheck "$style" \
				'QuickCheck=QuickCheck' \
				'hedgehog=hedgehog' ;;
		*.csproj | *.fsproj)
			check "$f" dotnet FsCheck xml \
				'FsCheck=FsCheck' \
				'CsCheck=CsCheck' ;;
		Package.swift)
			check "$f" swift SwiftCheck c \
				'SwiftCheck=SwiftCheck' ;;
		rebar.config)
			check "$f" erlang proper percent \
				'proper=[{[:space:]]proper[,}[:space:]]' ;;
		composer.json)
			check "$f" php eris none \
				'eris="giorgiosironi/eris"' ;;
		esac
	done |
	awk -F '\t' '
		{
			key = $1 "\t" $2
			if (!(key in seen)) { seen[key] = 1; order[++n] = key; sugg[key] = $4 }
			files[key] = files[key] (files[key] == "" ? "" : ",") $5
			cnt = split($3, l, ",")
			for (i = 1; i <= cnt; i++) {
				if (!((key, l[i]) in has)) {
					has[key, l[i]] = 1
					libs[key] = libs[key] (libs[key] == "" ? "" : ",") l[i]
				}
			}
		}
		END {
			for (i = 1; i <= n; i++) {
				k = order[i]
				split(k, p, "\t")
				if (libs[k] != "") printf "found\t%s\t%s\t%s\t%s\n", p[2], p[1], libs[k], files[k]
				else printf "missing\t%s\t%s\t%s\t%s\n", p[2], p[1], sugg[k], files[k]
			}
		}'
