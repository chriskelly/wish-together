# Core architecture

Scope: what `lib/core/` is responsible for, its entry points, and the startup order
that wires them. Read before adding a shared type or changing `lib/main.dart`.
Paths are relative to `lib/core/`, then to the repository root.

## Responsibility

- Base data access (`FirebaseRepository<T>`) — see `docs/data-access.md`.
- Navigation and the auth/onboarding redirect contract (`router.dart`) — see `docs/router.md`.
- Dependency wiring (`service_locator.dart`) and the getIt bridge for screen state
  (`providers.dart`) — see `docs/state.md`.
- App theming (`theme.dart`) — see `docs/design-system.md`.
- The reporting façade (`logging/`) — typed events, identifier derivation, and the
  breadcrumb allowlist; see `logging/AGENTS.md`.

## Entry points

Start from the composition roots and contracts the rest of the app imports. List the
current top-level files with `find lib/core -maxdepth 1 -name '*.dart' | sort`; `data/` and
`logging/` hold the repository base and the reporting seam.

- `data/firebase_repository.dart` and `firestore_target.dart` — `FirebaseRepository<T>` is
  the repository base, and `resolveFirestoreDatabaseId` / `createFirestoreInstance` select
  the database at build time (`WT_FIRESTORE_DATABASE`); see `docs/data-access.md`.
- `service_locator.dart` and `providers.dart` — `setupServiceLocator({firestore, appLog,
  authSession})` / `getIt` register the log, repositories and use cases, and
  `disableAutomaticRetry` is the root retry policy behind the bridge providers.
  `firestore` and `authSession` are composition seams: production passes neither; a caller
  with its own supplies it. A supplied session that is not an `AuthService` makes
  `getIt<AuthService>()` throw, so the sign-in, verification and deletion screens are
  unbuildable for it. See `docs/state.md`.
- `router.dart`, `route_state.dart`, `entity_edit_page.dart` and `route_error_page.dart` —
  `createRouter` / `handleRedirect` are the router contract, `RouteErrorPage` is the explicit
  error page passed to `errorPageBuilder`, `routeExtra` is the one sanctioned read of a
  navigation extra (with `RouteUnavailablePage` / `routeUnavailableMessage` as its restore
  fallback), and `EntityEditLoader<T>` / `EntityNotFoundPage` provide shared id loading and
  the missing-entity fallback for edit routes. See `docs/router.md`.
- `logging/` — `AppLog` is the typed reporting facade, `LogSink` the sink seam, and
  `SessionContext` carries the launch identifiers; see `logging/AGENTS.md` and
  `logging/docs/pipeline.md`.
- `app_urls.dart` and `deep_links.dart` — `appOrigin` is the canonical origin,
  `locationFromUniversalLink` maps allowlisted Universal Links to locations, and
  `DeepLinkService` delivers iOS links with a startup queue and warm-link callback; see
  `docs/deep-links.md`.
- `design_tokens.dart` and `theme.dart` — brand values, geometry and the type scale live in
  `design_tokens.dart`; `lightTheme` / `darkTheme` are the only theme entry points. See
  `docs/design-system.md`.

The remaining top-level files are small shared helpers: `platform_info.dart` supplies the
injectable `PackageInfoLoader` seam and the shared `isNativeIos(...)` predicate,
`fab_layout.dart` holds the floating-action-button bottom reserve, and `keyboard_dismissal.dart`
installs the app-wide downward-swipe keyboard dismissal in `MaterialApp.builder`, covering every
route and dialog.

## Data flow

`lib/main.dart` installs the path URL strategy and constructs `DeepLinkService` before
Firebase, so an iOS link received while startup is still working is queued. It then reads the
build identity: with a DSN the Sentry wrapper reads it before `SentryFlutter.init`; without one,
`_startUp` starts the read and initializes Firebase concurrently (the iOS package-info call
overlaps init) and awaits it afterwards. It builds the launch diagnostics (`SessionContext`,
`AppLog`, `ConsoleSink`, and `SentrySink` when a DSN is configured), registers the log in the
locator, activates App Check, and asks `AppUpdateService`
whether the running build is still supported. If it is, `_startApp` resolves the start location
— a queued link, else the platform's initial route (the browser path and query on web), else
`/` — seeds the session route, emits `sessionStart`, mounts
`createRouter(getIt<AuthSession>(), initialLocation: …)` via `MaterialApp.router`, and attaches
the router for warm links; if not, the blocking `UpdateRequiredApp` is mounted and the router is
never created. `SentryFlutter.init` wraps that same startup only when `WT_SENTRY_DSN` is set.
`WishTogetherApp` wraps `MaterialApp.router` in the one root `ProviderScope` and wraps its pages in
`KeyboardDismissal`, so a downward swipe hides the on-screen keyboard. Migrated pages read
collaborators through the bridge providers in `providers.dart` and keep screen state in their
feature's `presentation/providers/`; the auth, group-form, wishlist-form and item-form pages
still resolve `getIt` directly. The edit routes' loaders are provider-backed while the form
widgets they wrap keep resolving use cases through `getIt`. Repositories are never constructed
inline. The bridge still resolves its value from `getIt`, which constructor injection replaces
feature by feature.

## How it is tested

`test/core/service_locator_test.dart` pins that every repository (including the item
sub-repository) receives the one build Firestore instance.
