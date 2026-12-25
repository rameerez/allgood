## [Unreleased]

- The example configuration now registers without downloading a remote photo. Its image checks generate a JPEG locally on demand, compare uploaded and downloaded bytes, and clean up their files.

## [0.4.1] - 2026-12-25

- Fixed daily limits expiring after one hour and failed checks that could never retry in the memory fallback. Each check now uses its actual local hour or day and keeps late results in their original period.
- Reserve limited checks with cache counters. Serialize first use on a single Solid Cache database. Keep names with the same slug independent.
- Resolve relative times through the engine’s view helpers. Ordinary checks no longer write unused results or probe the cache.

## [0.4.0] - 2026-12-25

- Added optional `Allgood::HostCapacity.disk_percent(path = "/")` and `memory_percent` helpers for POSIX disks and Linux memory. The examples now fail when a measurement is unavailable. Apps using an earlier example can replace the shell pipelines in `config/allgood.rb` with the new helpers.

## [0.3.1] - 2026-10-21

- Fixed checks declared with a literal falsy condition, like `check "...", if: false`. The `if:` option was ignored when its value was `false` or `nil`, so those checks ran instead of being skipped. They are now skipped, as the option says.
- Changed the example "Database migrations are up to date" check in the README and `examples/allgood.rb` to ask only the primary database whether it needs migrating. The previous example called `ActiveRecord::Migration.check_all_pending!`, which walks every configured connection pool and could push the healthcheck page past its timeout under load in apps with several databases.
- Added a test suite that runs on CI against Rails 7.2, 8.0 and 8.1.

## [0.3.0] - 2024-10-27

- Added rate limiting for expensive checks with the `run: "N times per day/hour"` option
- Added a cache mechanism to store check results and error states, which allows for rate limiting and avoiding redundant runs when checks fail
- Added automatic cache key expiration
- Added error handling and feedback for rate-limited checks

## [0.2.0] - 2024-10-26

- Improved the `allgood` DSL by adding optional conditionals on when individual checks are run
- Allow for environment-specific checks with `only` and `except` options (`check "Test Check", only: [:development, :test]`)
- Allow for conditional checks with `if` and `unless` options, which can be procs or any other condition (`check "Test Check", if: -> { condition }`)
- Added visual indication of skipped checks in the healthcheck page
- Improved developer experience by showing why checks were skipped (didn't meet conditions, environment-specific, etc.)
- New DSL changes are fully backward compatible with the previous version (new options are optional, and checks will run normally if they are not specified), so the new version won't break existing configurations
- Changed configuration loading to happen after Rails initialization so we fix the segfault that could occur when requiring gems in the `allgood.rb` configuration file before Rails was initialized

## [0.1.0] - 2024-08-22

- Initial release
