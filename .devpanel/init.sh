#!/usr/bin/env bash
# Builds the groups.drupal.org demo on launch (Drupal Forge / DevPanel template
# "Script Run Start: init.sh"). Mirrors the module's scripts/demo/build.sh and its
# validated Tugboat config:
#   composer install (committed lock) -> site:install minimal
#   -> recipe groupsdrupalorg_first_demo -> administrator role for admin
#   -> seed.php -> post-events-seed.php -> theme-fixtures.php
#   -> group-events-seed.php -> cache:rebuild -> guard.
#
# Re-runs on a database that already holds the built demo only run updb: the
# seed scripts are not idempotent, so they run once, on a fresh install. A
# database left behind by a failed first build (no completion marker) is
# rebuilt from scratch. The guard at the end fails init unless the demo Groups
# and events exist, because a no-op build can exit 0.
#
# Admin login: admin / admin (the demo's documented login; the DevPanel
# template's User Login / Password must match). Demo people's password is in
# the module's scripts/demo/README.md.
export PATH="$APP_ROOT/vendor/bin:$PATH"
if [ -n "${DEBUG_SCRIPT:-}" ]; then
  set -x
fi
set -euo pipefail
cd $APP_ROOT

mkdir -p logs
LOG_FILE="logs/init-$(date +%F-%T).log"
exec > >(tee $LOG_FILE) 2>&1

TIMEFORMAT=%lR
# The Composer security audit stays ON (the starter template turned it off).
# Launches run `composer install` from the committed lock, which the audit does
# not block; the sync that moves the lock runs `composer update`, where the
# audit refuses insecure releases (e.g. Drupal core below 11.4.10).
# For faster performance, don't install dev dependencies.
export COMPOSER_NO_DEV=1
export COMPOSER_MEMORY_LIMIT=-1

# The recipe and the seed scripts exceed PHP's default 128 MB memory limit.
# Raise it for this script's PHP processes only, through an extra ini scan
# directory (a leading ":" keeps the image's own conf.d). `php -d ... vendor/bin/drush`
# would not work: vendor/bin/drush is a shell wrapper and drops the -d.
PHP_EXTRA_INI_DIR="$APP_ROOT/.devpanel/php"
export PHP_INI_SCAN_DIR="${PHP_INI_SCAN_DIR:-}:$PHP_EXTRA_INI_DIR"
if [ "$(php -r 'echo ini_get("memory_limit");')" != "-1" ]; then
  echo "ERROR: memory_limit is not raised (PHP_INI_SCAN_DIR=$PHP_INI_SCAN_DIR)." >&2
  exit 1
fi

MODULE_DIR="$APP_ROOT/web/modules/contrib/groupsdrupalorg"
DEMO_DIR="$MODULE_DIR/scripts/demo"
BUILT_KEY=groupsdrupalorg_drupalforge.demo_built
ADMIN_NAME=admin
ADMIN_PASS=admin

#== Remove root-owned files.
echo
echo Remove root-owned files.
time sudo rm -rf lost+found

#== Composer install.
echo
if [ -f composer.json ]; then
  if composer show cweagans/composer-patches ^2 &> /dev/null; then
    echo 'Update patches.lock.json.'
    time composer prl
    echo
  fi
else
  echo 'Generate composer.json.'
  time source .devpanel/composer_setup.sh
  echo
fi
# Install exactly what composer.lock pins (the tracked module commit, core and
# the patched Advanced Comment Threads). Never `update` on launch.
time composer -n install --no-progress

for f in "$MODULE_DIR/groupsdrupalorg.info.yml" \
  "$MODULE_DIR/recipes/groupsdrupalorg_first_demo/recipe.yml" \
  "$DEMO_DIR/seed.php" \
  "$APP_ROOT/web/themes/contrib/bluecheese/bluecheese.info.yml"; do
  if [ ! -f "$f" ]; then
    echo "ERROR: $f is missing after composer install." >&2
    exit 1
  fi
done
if ! grep -q 'include \$devpanel_settings;' web/sites/default/settings.php; then
  echo "ERROR: web/sites/default/settings.php does not include settings.devpanel.php." >&2
  exit 1
fi

#== Create the private files directory.
if [ ! -d private ]; then
  echo
  echo 'Create the private files directory.'
  time mkdir -m 2775 private
fi

#== Create the config sync directory.
if [ ! -d config/sync ]; then
  echo
  echo 'Create the config sync directory.'
  time mkdir -pm 2775 config/sync
fi

#== Build the demo, or update an existing one.
echo
BUILD=yes
if [ -n "$(drush status --field=db-status)" ]; then
  if [ "$(drush state:get $BUILT_KEY 2>/dev/null || :)" = "1" ]; then
    BUILD=no
  else
    echo 'The database holds no completed demo build (a failed first launch?): rebuilding it.'
  fi
fi

if [ "$BUILD" = yes ]; then
  echo 'Install Drupal (minimal).'
  time drush -n site:install minimal --account-name="$ADMIN_NAME" \
    --account-pass="$ADMIN_PASS" --site-name="groups.drupal.org"
  echo
  echo 'Apply the groupsdrupalorg_first_demo recipe.'
  time drush -n recipe "$MODULE_DIR/recipes/groupsdrupalorg_first_demo"
  time drush -n user:role:add administrator "$ADMIN_NAME"
  time drush cache:rebuild
  echo
  echo 'Seed people, Groups, posts and replies.'
  time drush php:script "$DEMO_DIR/seed.php"
  echo
  echo "Seed drupal.org events on posts (live feed; recorded fixture when offline)."
  time drush php:script "$DEMO_DIR/post-events-seed.php"
  echo
  echo 'Apply theme fixtures.'
  time drush php:script "$DEMO_DIR/theme-fixtures.php"
  echo
  echo "Seed each demo Group's picked events."
  time drush php:script "$DEMO_DIR/group-events-seed.php"
  time drush cache:rebuild
else
  echo 'Update database.'
  time drush -n updb
  time drush cache:rebuild
fi

#== Guard: fail unless the demo was actually seeded.
echo
groups=$(drush php:eval 'echo \Drupal::entityQuery("group")->accessCheck(FALSE)->count()->execute();')
events=$(drush php:eval 'echo \Drupal::entityQuery("dorg_event")->accessCheck(FALSE)->count()->execute();')
echo "Guard: $groups groups, $events events."
if [ "$groups" -lt 4 ] || [ "$events" -lt 1 ]; then
  echo "ERROR: the demo is not seeded (need at least 4 groups and 1 event)." >&2
  exit 1
fi
if [ "$BUILD" = yes ]; then
  drush state:set $BUILT_KEY 1
fi

#== Warm up caches.
echo
echo 'Run cron.'
time drush cron
echo
echo 'Populate caches.'
time drush cache:warm &> /dev/null || :
time .devpanel/warm
time .devpanel/warm /user/login

#== Fix ownership for strict permissions.
echo
echo 'Fix ownership for strict permissions.'
time sudo chmod 2775 -R web/sites/default/files private config/sync
time sudo chown -R ${APACHE_RUN_USER:=www-data}:${APACHE_RUN_GROUP:=www-data} web/sites/default/files private config/sync

#== Finish measuring script time.
INIT_DURATION=$SECONDS
INIT_HOURS=$(($INIT_DURATION / 3600))
INIT_MINUTES=$(($INIT_DURATION % 3600 / 60))
INIT_SECONDS=$(($INIT_DURATION % 60))
printf "\nTotal elapsed time: %d:%02d:%02d\n" $INIT_HOURS $INIT_MINUTES $INIT_SECONDS
