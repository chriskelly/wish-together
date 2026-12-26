# Router

Scope: the `go_router` graph, the redirect contract that gates onboarding, and
the URL allowlist behind Universal Links. Read before adding a route or changing
a redirect. Paths are relative to `lib/core/`, then to the repository root.

`createRouter` builds a `GoRouter` whose `refreshListenable` re-evaluates on auth changes
and whose `redirect` delegates to the pure function `handleRedirect(uriString, AuthSession,
{UserRepository?})`. Keeping the logic in `handleRedirect` is what makes it unit-testable.
`AuthListenable` is the only app-wide auth subscription: on every transition it calls
`AppLog.setUserRef(uid)` and emits an `AuthStateEvent` (including `signedOut`), tolerating a
missing `AppLog` so tests can build a router with only a `UserRepository`. It listens to the
session's `uidChanges` (ids, not Firebase users) and reads `providerIds` from the session at
the moment of the change, because the stream cannot carry the provider list.
`RouteChangeRecorder` listens to `router.routerDelegate`, because `GoRouter.observers` sees only
Navigator push/pop and would miss `go()`, redirects and deep links, while the route-information
notifier does not notify on Navigator/AppBar/system back. It records one `routeChanged` per
visible route *pattern* change, seeded with the initial location (from the route-information
provider while the delegate configuration is still empty before mount), so startup and redirect
re-entry are not double-logged; two ids on the same route are one record by design. The value is
the *visible* location: a pushed page reports its own location, a pop reports the page
underneath, and a redirect reports the destination the user landed on (a signed-out
`/wishlist/abc` records `/login`). Error routes have an empty match list, so they report the
redacted error location from `currentConfiguration.uri` rather than calling `router.state`.
`startApp` still records the opened deep-link location first before the router resolves; if that
redirects, the recorder follows with the visible destination.
`createRouter` takes an optional `userRepository`, defaulting to
`getIt<UserRepository>()`; `lib/main.dart` relies on that default, while tests and alternative
composition roots may inject one. It also takes an optional `initialLocation` (a path such
as `/join?group=123`): `main.dart` passes a queued Universal Link or, on web, the browser path
and query, so the session route and the router start from the same value.
`handleRedirect`'s fallback is for direct callers and tests.

## Pages and the app-type check

go_router 18 picks its default page by looking for `material_ui`'s `MaterialApp` in the
widget tree. This app mounts the Flutter SDK's `MaterialApp.router` (`lib/main.dart`), so
go_router's fallback would turn every route into a `NoTransitionPage` and the error page
into its bare `ErrorScreen`. Every `GoRoute` therefore goes through `_materialRoute`, which
supplies a Flutter `MaterialPage` and runs the route builder in a `Builder` under the page,
and `createRouter` supplies an `errorPageBuilder` that wraps `RouteErrorPage` in the same
page type. Do not migrate the app to `material_ui` to make the automatic detection pass, and
do not add a route with a bare `builder` and no page. The page type is pinned by
`test/core/router_pages_test.dart`.

## Invariants

- A logged-out user is redirected to `/login`, preserving the original destination in the
  `redirect_to` query parameter. `/login` and `/verify` never redirect while logged out.
- A logged-in user whose `User.hasDisplayName` is false — no display name, or one with no
  content once trimmed — is redirected to `/profile` (also preserving `redirect_to`), so
  onboarding completes before any other page renders.
- A logged-in user on `/login` is sent to `redirect_to` or `/`.
- Every redirect for a logged-in user calls `UserRepository.getOrCreateUser`, so the
  `users/{uid}` document is created lazily on first navigation.
- Web routes are **real paths** (`usePathUrlStrategy`): `/join?group=…`, `/group/<id>`,
  `/wishlist/<id>`. The router receives in-app locations (path + query) only; hash URLs are
  not supported (`docs/deep-links.md`).
- `redirect_to` is forwarded verbatim as a location; it is never normalized from a fragment
  or an absolute URL.
- The wishlist, item and group edit routes stay nested under their detail routes and take
  their ids from the path; names and paths are unchanged. Each wraps the existing form in the
  shared `EntityEditLoader<T>` (`lib/core/entity_edit_page.dart`) watching `wishlistProvider`,
  `groupProvider`, or `wishlistItemProvider` keyed by `(wishlistId, itemId)`. A reload or
  direct edit URL opens the editor by id with no extra. Missing, deleted or unreadable initial
  snapshots render `EntityNotFoundPage` (the loader stops watching after a terminal initial
  error so the auto-disposed stream cancels; re-entering retries), while a later stream error
  retains the loaded form. A missing or blank path id redirects safely and the builder falls
  back to `EntityNotFoundPage`.
- Edit actions use `goNamed`, so the edit path is the browser address and reload and browser
  back go through it. The create-item route uses `pushNamed` and is not URL-addressable until
  saved: it still requires `CreateItemRouteArgs` for a per-push leave guard, so two create
  forms cannot detach each other's guard; a browser back while the draft is unsaved asks the
  same question. A create deep link or reload without its args redirects to the list, and
  without a wishlist id to home; a restore that still reaches the builder renders
  `RouteUnavailablePage`.
- The item edit route owns one `ItemFormLeaveGuard` per route instance and shares it between
  its `onExit` and the loaded form, so the browser-back prompt works with no extra after a
  reload or deep link. The form attaches its handler, detaches only its own handler, and moves
  it if the guard widget changes; wishlist and group forms keep no unsaved-changes guard.
- Navigation `extra` is advisory, never part of the URL. Browser-history restore and a router
  refresh re-parse the encoded match list, whose codec cannot serialise a leave guard or a
  domain object, so a restored page can be rebuilt with no extra even though the original push
  carried one. Edit routes no longer read extras (`EditItemRouteArgs` is removed); the create
  and verification routes read extras only through `routeExtra` (`route_state.dart`), which
  checks the requested type, and a restore that still reaches a route builder without its extra
  renders a safe fallback (`RouteUnavailablePage` for create, the invalid-link copy for
  verification) instead of a throwing build. Only `route_state.dart` reads a navigation extra
  directly; a source scan rejects a direct read elsewhere and an immediately null-checked
  `routeExtra` result as a backstop.

## How it is tested

Router, edit-loader and deep-link tests live under `test/core/`, and each feature's id-loading
forms are covered beside its own page tests. List the current core files with
`find test/core -maxdepth 1 -name '*_test.dart' | sort`; each file is named for the unit under
test, and each test for the behaviour it pins.
