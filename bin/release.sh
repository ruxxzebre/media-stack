#!/bin/sh
# Tags a release whose installer installs exactly that release.
#   bin/release.sh v1.0.0-rc1
# The tag gets its own commit (not on main) in which install.ps1's $MediaStackRef and the
# documented one-liners name the tag, so the line you hand out can never pick up later changes.
set -eu
tag=${1:-}
case $tag in
v[0-9]*.[0-9]*.[0-9]*) ;;
*)
	echo 'Usage: bin/release.sh v1.2.3 (or v1.2.3-rc1)' >&2
	exit 1
	;;
esac
git diff --quiet && git diff --cached --quiet || {
	echo 'Commit or stash your changes first.' >&2
	exit 1
}
git fetch -q origin
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || {
	echo 'HEAD is not origin/main; push or pull first.' >&2
	exit 1
}
git checkout -q --detach
sed -i.bak "s/^\$MediaStackRef = 'main'\$/\$MediaStackRef = '$tag'/" install.ps1 && rm install.ps1.bak
if ! grep -q "^\$MediaStackRef = '$tag'\$" install.ps1; then
	git checkout -q -- install.ps1
	git checkout -q -
	echo 'Could not set $MediaStackRef in install.ps1.' >&2
	exit 1
fi
for file in README.md install.ps1 uninstall.ps1; do
	sed -i.bak "s#ruxxzebre/media-stack/main/#ruxxzebre/media-stack/$tag/#g" "$file" && rm "$file.bak"
done
git commit -qam "Release $tag"
git tag -a "$tag" -m "media-stack $tag"
git checkout -q -
git push -q origin "$tag"
# A GitHub release: the panel's Update follows the latest one. Release candidates are
# pre-releases, so installs of a final release never update to one.
case $tag in
*-*) gh release create "$tag" --verify-tag --prerelease --title "$tag" --notes "Release candidate $tag" ;;
*) gh release create "$tag" --verify-tag --title "$tag" --notes "media-stack $tag" ;;
esac
echo "Tagged $tag. Install line:"
echo "  irm https://raw.githubusercontent.com/ruxxzebre/media-stack/$tag/install.ps1 | iex"
