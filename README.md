# groups.drupal.org demo for Drupal Forge

A [Drupal Forge](https://www.drupalforge.org) launch wrapper for the
groups.drupal.org demo, the [`drupal/groupsdrupalorg`](https://www.drupal.org/project/groupsdrupalorg)
module developed on git.drupalcode.org. Created from
[`drupalforge/starter_template`](https://github.com/drupalforge/starter_template).
A launch builds the same site as the module's Tugboat preview: Drupal 11.4 with
the `groupsdrupalorg_first_demo` recipe, seeded people, Groups, threaded posts
and drupal.org events, on the `gdo_bluecheese` theme.

Log in as **admin / admin**. The demo people's password is in the module's
`scripts/demo/README.md`.

## Launch

**TODO:** link the published Drupal Forge template page.

## Tracked source

[`source.json`](source.json) is the one place that names the tracked module
source: the git.drupalcode.org `project` path (canonical `project/groupsdrupalorg`
or an issue fork) and its `branch`. `sha` is written from `composer.lock`; do
not edit it. To change or refresh the source, edit `source.json`, then in a
PHP 8.3 container (`devpanel/php:8.3-base`) run:

    php scripts/source.php apply   # rewrites composer.json, updates composer.lock, records the sha
    php scripts/source.php check   # CI runs this: composer.json/lock must match source.json

The patches the module carries for Advanced Comment Threads are copied into
[`patches/`](patches) (they must exist before the module is installed). Refresh
them from the module's `patches/act-*.patch` whenever the source moves.

## How a launch builds the demo

`.devpanel/init.sh` runs `composer install` from the committed lock, then
`site:install minimal`, the `groupsdrupalorg_first_demo` recipe, the
administrator role for admin, the module's `scripts/demo` seeds
(`seed.php`, `post-events-seed.php` (live drupal.org events feed, recorded
fixture when offline), `theme-fixtures.php`, `group-events-seed.php`) and a
cache rebuild. It fails unless at least 4 Groups and 1 event exist. A re-run on
a built database only runs `updb`; the seeds run once. PHP's memory limit is
raised for init's processes only (`.devpanel/php/zz-memory.ini`).

The Composer security audit stays on. PHP 8.3 is used everywhere (the demo is
validated on 8.3).

## CI and the quick-start image

`.github/workflows/docker-publish-template.yml` builds the demo with
`init.sh` in `devpanel/php:8.3-base` + MySQL 8.0, verifies it with
`scripts/verify.sh` (status codes, counts, versions, admin login), re-runs init
to prove it is idempotent, and, in the
[`drupalforge/groupsdrupalorg-drupalforge`](https://github.com/drupalforge/groupsdrupalorg-drupalforge)
fork only, dumps the database and files (`.devpanel/create_quickstart.sh`) and
pushes the container to Docker Hub as the quick-start image.

## The drupalforge fork

Drupal Forge reads
[`drupalforge/groupsdrupalorg-drupalforge`](https://github.com/drupalforge/groupsdrupalorg-drupalforge),
a fork of this repository that must stay identical to `main` here (no commits of
its own). Whatever pushes to `main` here must then sync the fork with
`POST /repos/drupalforge/groupsdrupalorg-drupalforge/merge-upstream`
(`{"branch": "main"}`); that push is what builds and publishes the image.

## Local development

Run this repository with [DDEV](https://ddev.com) or a dev container (PHP 8.3);
both run `.devpanel/init.sh`. Or headless, as CI does:

    docker run -d --name gdo-db -e MYSQL_ROOT_PASSWORD=root -e MYSQL_DATABASE=drupaldb \
      -e MYSQL_USER=user -e MYSQL_PASSWORD=password mysql:8.0
    # then a devpanel/php:8.3-base container on the same network with APP_ROOT,
    # WEB_ROOT, DP_APP_ID and DB_* set as in the workflow, the repository copied
    # to /var/www/html, and: .devpanel/init.sh && scripts/verify.sh

## Support

Issues: <https://github.com/Performant-Labs/groupsdrupalorg-drupalforge/issues>.
Module issues: <https://www.drupal.org/project/issues/groupsdrupalorg>.
