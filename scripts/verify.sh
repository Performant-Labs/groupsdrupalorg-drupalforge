#!/usr/bin/env bash
# Verifies a built groups.drupal.org demo by status codes, page content, counts
# and versions, not by exit codes. Run inside the web container after
# .devpanel/init.sh (CI runs it; see .github/workflows/docker-publish-template.yml).
#
#   BASE_URL  where Apache answers (default http://localhost)
#   ADMIN_PASS  admin's password (default admin, as init.sh sets it)
set -uo pipefail
export PATH="$APP_ROOT/vendor/bin:$PATH"
cd "$APP_ROOT"

BASE_URL="${BASE_URL:-http://localhost}"
ADMIN_PASS="${ADMIN_PASS:-admin}"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
FAILED=0

pass() { echo "PASS  $*"; }
fail() { echo "FAIL  $*"; FAILED=1; }

# fetch PATH -> sets CODE, body in $TMP/body
fetch() {
  CODE=$(curl -sS -o "$TMP/body" -w '%{http_code}' --max-time 120 "$BASE_URL$1" "${@:2}" || echo 000)
}

expect_200() {
  fetch "$1"
  if [ "$CODE" = 200 ]; then pass "$1 -> 200"; else fail "$1 -> $CODE"; fi
}

contains() {
  if grep -qF -- "$2" "$TMP/body"; then pass "$1 shows \"$2\""; else fail "$1 does not show \"$2\""; fi
}

eval_php() { drush php:eval "$1" 2>/dev/null; }

#== Versions and theme.
core=$(drush status --field=drupal-version)
theme=$(drush config:get system.theme default --format=string)
php_version=$(php -r 'echo PHP_VERSION;')
echo "Drupal $core, theme $theme, PHP $php_version"
if php -r 'exit(version_compare($argv[1], "11.4.12", ">=") ? 0 : 1);' "$core"; then pass "core $core >= 11.4.12"; else fail "core $core < 11.4.12"; fi
if [ "$theme" = gdo_bluecheese ]; then pass "default theme gdo_bluecheese"; else fail "default theme is $theme"; fi

#== Counts (Tugboat reference: 7 groups, 9 users, 15 nodes, 28 comments).
groups=$(eval_php 'echo \Drupal::entityQuery("group")->accessCheck(FALSE)->count()->execute();')
users=$(eval_php 'echo \Drupal::entityQuery("user")->accessCheck(FALSE)->condition("uid", 0, ">")->count()->execute();')
nodes=$(eval_php 'echo \Drupal::entityQuery("node")->accessCheck(FALSE)->count()->execute();')
comments=$(eval_php 'echo \Drupal::entityQuery("comment")->accessCheck(FALSE)->count()->execute();')
events=$(eval_php 'echo \Drupal::entityQuery("dorg_event")->accessCheck(FALSE)->count()->execute();')
echo "Counts: groups=$groups users=$users nodes=$nodes comments=$comments events=$events"
[ "$groups" = 7 ] && pass "7 groups" || fail "groups=$groups (expected 7)"
[ "$users" = 9 ] && pass "9 users" || fail "users=$users (expected 9)"
[ "$nodes" = 15 ] && pass "15 nodes" || fail "nodes=$nodes (expected 15)"
[ "$comments" = 28 ] && pass "28 comments" || fail "comments=$comments (expected 28)"
[ "${events:-0}" -gt 0 ] && pass "$events events" || fail "no events"

#== Pages (anonymous).
expect_200 /
expect_200 /groups
for name in "Drupal Japan" "Drupal Chicago" "Accessibility" "Drupal Association"; do
  contains /groups "$name"
done
expect_200 /user/login

# The threaded discussion: 13 replies rendered by Advanced Comment Threads.
replies=$(eval_php 'echo \Drupal::entityQuery("comment")->accessCheck(FALSE)->condition("entity_id", 2)->condition("entity_type", "node")->count()->execute();')
[ "$replies" = 13 ] && pass "/node/2 has 13 replies" || fail "/node/2 has $replies replies (expected 13)"
expect_200 /node/2
rendered=$(grep -o 'role="treeitem"' "$TMP/body" | wc -l | tr -d ' ')
[ "$rendered" -ge 13 ] && pass "/node/2 renders $rendered ACT tree items" || fail "/node/2 renders $rendered ACT tree items (expected >= 13)"

# Posts carrying a drupal.org event card, and each Group's events page.
event_nodes=$(eval_php '
  $ids = [];
  foreach (\Drupal::service("entity_field.manager")->getFieldMap()["node"] ?? [] as $field => $info) {
    if (str_contains($field, "event")) {
      $ids = array_merge($ids, array_values(\Drupal::entityQuery("node")->accessCheck(FALSE)->exists($field)->execute()));
    }
  }
  echo implode(" ", array_unique($ids));')
if [ -n "$event_nodes" ]; then
  for nid in $event_nodes; do expect_200 "/node/$nid"; done
else
  fail "no posts with an event field value"
fi
chicago=$(eval_php '$g = \Drupal::entityQuery("group")->accessCheck(FALSE)->condition("label", "Drupal Chicago")->execute(); echo reset($g) ?: "";')
if [ -n "$chicago" ]; then
  chicago_path=$(eval_php "echo \\Drupal\\group\\Entity\\Group::load($chicago)->toUrl()->toString();")
  expect_200 "$chicago_path"
  for route in events; do
    fetch "$chicago_path/$route"
    if [ "$CODE" = 200 ]; then pass "$chicago_path/$route -> 200"; else echo "INFO  $chicago_path/$route -> $CODE"; fi
  done
else
  fail "no Drupal Chicago group"
fi

#== Admin login with the credentials init sets.
jar="$TMP/jar"
fetch /user/login -c "$jar"
build_id=$(grep -o 'name="form_build_id" value="[^"]*"' "$TMP/body" | head -1 | sed 's/.*value="//; s/"$//')
CODE=$(curl -sS -o /dev/null -w '%{http_code}' -b "$jar" -c "$jar" --max-time 120 \
  --data-urlencode "name=admin" --data-urlencode "pass=$ADMIN_PASS" \
  --data-urlencode "form_build_id=$build_id" --data-urlencode "form_id=user_login_form" \
  --data-urlencode "op=Log in" "$BASE_URL/user/login" || echo 000)
[ "$CODE" = 303 ] && pass "admin login POST -> 303" || fail "admin login POST -> $CODE"
fetch /admin/people -b "$jar"
if [ "$CODE" = 200 ]; then pass "/admin/people as admin -> 200"; else fail "/admin/people as admin -> $CODE"; fi

#== No PHP fatals logged.
fatals=$(eval_php 'echo \Drupal::database()->query("SELECT COUNT(*) FROM {watchdog} WHERE type = :t AND severity <= 3 AND (message LIKE :f OR message LIKE :e)", [":t" => "php", ":f" => "%Fatal%", ":e" => "%Error%"])->fetchField();' || echo "?")
[ "$fatals" = 0 ] && pass "no PHP errors in watchdog" || fail "watchdog has $fatals PHP errors"

echo
if [ "$FAILED" = 0 ]; then echo "VERIFY: PASS"; else echo "VERIFY: FAIL"; fi
exit $FAILED
