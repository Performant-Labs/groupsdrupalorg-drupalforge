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
# Users counts every user record, anonymous (uid 0) included, as Tugboat's count did.
users=$(eval_php 'echo \Drupal::entityQuery("user")->accessCheck(FALSE)->count()->execute();')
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

# Posts carrying a drupal.org event card render the event (labels as HTML-escaped).
event_posts=$(eval_php '
  $storage = \Drupal::entityTypeManager()->getStorage("node");
  foreach ($storage->loadMultiple(\Drupal::entityQuery("node")->accessCheck(FALSE)->exists("field_post_event")->execute()) as $node) {
    echo $node->id(), "\t", htmlspecialchars((string) $node->get("field_post_event")->entity?->label(), ENT_QUOTES), "\n";
  }')
if [ -z "$event_posts" ]; then
  fail "no posts with a drupal.org event"
fi
while IFS=$'\t' read -r nid label; do
  [ -n "$nid" ] || continue
  expect_200 "/node/$nid"
  contains "/node/$nid" "$label"
done <<< "$event_posts"

# Drupal Chicago's picked events render on its Group page.
chicago=$(eval_php '
  $ids = \Drupal::entityQuery("group")->accessCheck(FALSE)->condition("label", "Drupal Chicago")->execute();
  $group = $ids ? \Drupal\group\Entity\Group::load(reset($ids)) : NULL;
  if ($group) {
    echo $group->toUrl()->toString(), "\n";
    foreach ($group->get("field_group_events_upcoming")->referencedEntities() as $event) {
      echo htmlspecialchars($event->label(), ENT_QUOTES), "\n";
    }
  }')
chicago_path=$(head -1 <<< "$chicago")
if [ -n "$chicago_path" ]; then
  expect_200 "$chicago_path"
  chicago_events=$(tail -n +2 <<< "$chicago")
  if [ -z "$chicago_events" ]; then fail "Drupal Chicago has no picked upcoming events"; fi
  while read -r label; do
    [ -n "$label" ] && contains "$chicago_path" "$label"
  done <<< "$chicago_events"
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
