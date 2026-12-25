# Core architecture

Scope: what `lib/core/` is responsible for, its key types, and the startup order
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

## Key types

| Type | File | What it is |
| ---- | ---- | ---------- |
| `FirebaseRepository<T>` | `data/firebase_repository.dart` | Abstract base for feature repositories. |
| `resolveFirestoreDatabaseId` / `createFirestoreInstance` | `firestore_target.dart` | Build-time Firestore database selection (`WT_FIRESTORE_DATABASE`). |
| `createRouter(AuthSession, {UserRepository?, String? initialLocation})` / `handleRedirect(...)` | `router.dart` | The `go_router` graph and the redirect contract. |
| `RouteChangeRecorder` / `AuthListenable` | `router.dart` | The two instrumentation seams: one `routeChanged` per visible route pattern change, and the auth transition that owns `AppLog.setUserRef`. |
| `routeExtra<T>` / `RouteUnavailablePage` / `routeUnavailableMessage` | `route_state.dart` | The one sanctioned read of a navigation extra, and the create-route restore fallback when it is gone. |
| `EntityNotFoundPage` / `EntityEditLoader<T>` | `entity_edit_page.dart` | Shared id-loading state and missing-entity fallback for the edit routes. |
| `AppLog` / `LogSink` / `SessionContext` / `AppEvent` / `LogRecord` | `logging/` | The typed reporting seam (the facade is pure Dart; only the Sentry files know the SDK) and its vocabulary. |
| `appOrigin` / `locationFromUniversalLink(...)` | `app_urls.dart` | Canonical URL and the allowlisted Universal-Link → location mapping. |
| `DeepLinkService` | `deep_links.dart` | iOS link delivery (`app_links`) with a startup queue and a warm-link callback. |
| `setupServiceLocator({firestore, appLog, authSession})` / `getIt` | `service_locator.dart` | Registers the log (eagerly, when supplied), repositories and use cases. `firestore` and `authSession` are composition seams: production passes neither, a caller with its own supplies it. A supplied session that is not an `AuthService` makes `getIt<AuthService>()` throw, so the sign-in, verification and deletion screens are unbuildable for it. |
| `disableAutomaticRetry` / bridge providers | `providers.dart` | The root retry policy and the temporary getIt bridge presentation reads through; see `docs/state.md`. |
| `PackageInfoLoader` | `platform_info.dart` | The injectable `PackageInfo.fromPlatform` seam shared by the update gate and the build-identity read. |
| `isNativeIos(...)` | `platform_info.dart` | The shared native-iOS predicate behind the update, sign-in, deep-link and App Check gates. |
| `BrandPalette` / `BrandGeometry` / `buildTextTheme` | `design_tokens.dart` | Brand values, geometry and the type scale. |
| `fabReserve(BuildContext, {gap})` | `fab_layout.dart` | Bottom reserve that keeps a scrollable page's last row clear of a floating action button. |
| `KeyboardDismissal` | `keyboard_dismissal.dart` | App-wide downward-swipe gesture that unfocuses the keyboard. `WishTogetherApp` installs it in `MaterialApp.builder`, so it covers every route and dialog. |
| `lightTheme`, `darkTheme` | `theme.dart` | Material 3 themes built from `BrandPalette`; the only theme entry points. |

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
