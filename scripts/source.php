<?php

/**
 * @file
 * Keeps composer.json and composer.lock in step with source.json.
 *
 * source.json is the ONE place that names the tracked drupal/groupsdrupalorg
 * source: the git.drupalcode.org project path ("project/groupsdrupalorg" or an
 * issue fork such as "issue/groupsdrupalorg-3578779") and its branch. The
 * "sha" field is written by this script from composer.lock; do not edit it.
 *
 * Usage (from the repository root, inside a PHP 8.3 container with Composer):
 *   php scripts/source.php apply   Rewrite composer.json from source.json, run
 *                                  `composer update drupal/groupsdrupalorg`, and
 *                                  record the locked commit in source.json.
 *   php scripts/source.php check   Exit 1 unless composer.json, composer.lock
 *                                  and source.json agree.
 */

declare(strict_types=1);

const PACKAGE = 'drupal/groupsdrupalorg';
const REPO_KEY = 'groupsdrupalorg';

$root = dirname(__DIR__);
chdir($root);

function read_json(string $file): array {
  return json_decode((string) file_get_contents($file), TRUE, 512, JSON_THROW_ON_ERROR);
}

function write_json(string $file, array $data): void {
  file_put_contents($file, json_encode($data, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE) . "\n");
}

function expected(array $source): array {
  foreach (['project', 'branch'] as $key) {
    if (!is_string($source[$key] ?? NULL) || !preg_match('#^[A-Za-z0-9._/-]+$#', $source[$key])) {
      fwrite(STDERR, "source.json: \"$key\" is missing or invalid.\n");
      exit(2);
    }
  }
  return [
    'url' => 'https://git.drupalcode.org/' . $source['project'] . '.git',
    'constraint' => 'dev-' . $source['branch'],
  ];
}

function locked_reference(): ?string {
  if (!is_file('composer.lock')) {
    return NULL;
  }
  foreach (read_json('composer.lock')['packages'] ?? [] as $package) {
    if ($package['name'] === PACKAGE) {
      return $package['source']['reference'] ?? NULL;
    }
  }
  return NULL;
}

$mode = $argv[1] ?? '';
$source = read_json('source.json');
$want = expected($source);

if ($mode === 'apply') {
  $composer = read_json('composer.json');
  $composer['repositories'][REPO_KEY] = ['type' => 'vcs', 'url' => $want['url']];
  $composer['require'][PACKAGE] = $want['constraint'];
  write_json('composer.json', $composer);
  passthru('composer update --no-interaction --no-install ' . escapeshellarg(PACKAGE), $code);
  if ($code !== 0) {
    exit($code);
  }
  $sha = locked_reference();
  if ($sha === NULL) {
    fwrite(STDERR, "composer.lock has no " . PACKAGE . " source reference.\n");
    exit(1);
  }
  $source['sha'] = $sha;
  write_json('source.json', $source);
  echo "Tracking {$source['project']}@{$source['branch']} at $sha\n";
  exit(0);
}

if ($mode === 'check') {
  $composer = read_json('composer.json');
  $errors = [];
  if (($composer['repositories'][REPO_KEY]['url'] ?? NULL) !== $want['url']) {
    $errors[] = "composer.json repository url is not {$want['url']}";
  }
  if (($composer['require'][PACKAGE] ?? NULL) !== $want['constraint']) {
    $errors[] = "composer.json requires " . PACKAGE . " other than {$want['constraint']}";
  }
  $sha = locked_reference();
  if ($sha === NULL || $sha !== ($source['sha'] ?? NULL)) {
    $errors[] = 'composer.lock pins ' . ($sha ?? 'nothing') . ', source.json records ' . ($source['sha'] ?? 'nothing');
  }
  foreach ($errors as $error) {
    fwrite(STDERR, "source check: $error\n");
  }
  if ($errors) {
    fwrite(STDERR, "Run: php scripts/source.php apply\n");
    exit(1);
  }
  echo "OK: {$source['project']}@{$source['branch']} locked at $sha\n";
  exit(0);
}

fwrite(STDERR, "usage: php scripts/source.php apply|check\n");
exit(2);
