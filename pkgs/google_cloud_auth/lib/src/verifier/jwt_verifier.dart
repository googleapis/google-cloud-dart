// Copyright 2026 Google LLC
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     https://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

/// Design based on:
/// - https://github.com/googleapis/google-api-java-client/blob/main/google-api-client/src/main/java/com/google/api/client/googleapis/auth/oauth2/GoogleIdTokenVerifier.java
/// - https://github.com/googleapis/google-auth-library-python/blob/main/google/oauth2/id_token.py
library;

import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

import '../jwks/jwks_cache.dart';
import 'jws_parser.dart';
import 'jwt_verification_exception.dart';

/// The only signature algorithm this package accepts.
///
/// Deliberately not derived from the token's own `alg` header; see
/// [RFC 8725 §3.1](https://datatracker.ietf.org/doc/html/rfc8725#section-3.1).
const _requiredAlgorithm = 'RS256';

/// Reads a claim whose value must be a string, returning `null` if the claim
/// is absent or `null`.
///
/// Throws [MalformedJwtClaimsException] if the claim is not a string.
String? _stringClaim(Map<String, Object?> payload, String name) =>
    switch (payload[name]) {
      null => null,
      final String value => value,
      final value => throw MalformedJwtClaimsException(
        'The token "$name" claim must be a string, but was $value.',
      ),
    };

/// Reads a JWT `NumericDate` claim, returning `null` if it is absent or
/// `null`.
///
/// Throws [MalformedJwtClaimsException] if the claim is not a number or is
/// outside the range of [DateTime], rather than treating it as absent, which
/// would skip the checks made on it.
///
/// See [RFC 7519 §2](https://datatracker.ietf.org/doc/html/rfc7519#section-2).
DateTime? _timestamp(Map<String, Object?> payload, String name) {
  final value = payload[name];
  if (value == null) return null;
  if (value is num) {
    // A `NumericDate` has no maximum value defined in RFC 7519, but [DateTime]
    // does. `toInt` throws for the infinities that `jsonDecode` produces for
    // numbers too large for a double, and the constructor throws for values
    // outside the range of [DateTime]. The multiplication is done with doubles
    // because integers silently wrap around on native platforms, which could
    // turn an out-of-range value into an in-range one.
    try {
      return DateTime.fromMillisecondsSinceEpoch(
        (value.toDouble() * 1000).toInt(),
        isUtc: true,
      );
    } catch (_) {
      // Throws below.
    }
  }
  throw MalformedJwtClaimsException(
    'The token "$name" claim must be a NumericDate that DateTime can '
    'represent, but was $value.',
  );
}

/// Reads an `aud` claim, which may be a single string or a list of strings,
/// returning an empty list if it is absent or `null`.
///
/// Throws [MalformedJwtClaimsException] if the claim has any other form,
/// rather than dropping the parts that aren't strings, which would make the
/// token look like it names fewer audiences than it does.
///
/// See [RFC 7519 §4.1.3](https://datatracker.ietf.org/doc/html/rfc7519#section-4.1.3).
List<String> _audienceList(Object? audience) => switch (audience) {
  null => const [],
  final String value => [value],
  final List<Object?> values when values.every((value) => value is String) =>
    values.cast<String>(),
  _ => throw MalformedJwtClaimsException(
    'The token "aud" (audience) claim must be a string or a list of strings, '
    'but was $audience.',
  ),
};

/// Whether [audience] names at least one audience, and only audiences in
/// [allowed].
///
/// A token that is also intended for an audience outside [allowed] must be
/// rejected, even if it names an allowed audience too. See
/// [OpenID Connect Core 1.0 §3.1.3.7](https://openid.net/specs/openid-connect-core-1_0.html#IDTokenValidation).
///
/// As of 2026-12-18, there is no consensus on whether **every** audience
/// should be required or whether at least one is sufficient (aka **any**).
/// [RFC 9068 §4](https://datatracker.ietf.org/doc/html/rfc9068#section-4)
/// specifies the **any** behavior. Some libraries accept only a **single**
/// audience: `aud` must be a string, and a list never matches (this is
/// stricter than **every**).
///
/// **any**:
/// - `google-cloud-auth`: `idtoken::verifier`, via `jsonwebtoken` (Rust)
/// - `googleauth`: `IDTokens::Verifier` (Ruby)
/// - `google-auth`: `verify_token`, for JWKS via `PyJWT` (Python)
///
/// **every**:
/// - `google-api-client`: `GoogleIdTokenVerifier` (Java)
/// - `google-oauth-client`: `IdTokenVerifier` (Java)
/// - `Google.Apis.Auth`: `GoogleJsonWebSignature` (.NET)
///
/// **single**:
/// - `google-auth-library-oauth2-http`: `TokenVerifier` (Java)
/// - `cloud.google.com/go/auth`: `credentials/idtoken` (Go)
/// - `google-auth`: `verify_token`, for the default cert URL (Python)
/// - `google-auth-library`: `OAuth2Client.verifyIdToken` (Node)
/// - `google/auth`: `AccessToken::verify` (PHP)
bool _hasOnlyAllowedAudiences(List<String> audience, Set<String> allowed) =>
    audience.isNotEmpty && audience.every(allowed.contains);

/// A JSON Web Token (JWT) verified by [JwtVerifier.verify].
final class VerifiedJwt {
  /// The `sub` (subject) claim, or `null` if absent.
  ///
  /// See [RFC 7519 §4.1.2](https://datatracker.ietf.org/doc/html/rfc7519#section-4.1.2).
  final String? subject;

  /// The `iss` (issuer) claim, or `null` if absent.
  ///
  /// Guaranteed non-null when the verifier was configured with
  /// [JwtVerifier.issuers].
  ///
  /// See [RFC 7519 §4.1.1](https://datatracker.ietf.org/doc/html/rfc7519#section-4.1.1).
  final String? issuer;

  /// The `aud` (audience) claim, normalized to a list.
  ///
  /// Empty if the token carries no audience.
  ///
  /// See [RFC 7519 §4.1.3](https://datatracker.ietf.org/doc/html/rfc7519#section-4.1.3).
  final List<String> audience;

  /// The `exp` (expiration time) claim.
  ///
  /// See [RFC 7519 §4.1.4](https://datatracker.ietf.org/doc/html/rfc7519#section-4.1.4).
  final DateTime expiry;

  /// The `nbf` (not before) claim, or `null` if absent.
  ///
  /// See [RFC 7519 §4.1.5](https://datatracker.ietf.org/doc/html/rfc7519#section-4.1.5).
  final DateTime? notBefore;

  /// The `iat` (issued at) claim, or `null` if absent.
  ///
  /// See [RFC 7519 §4.1.6](https://datatracker.ietf.org/doc/html/rfc7519#section-4.1.6).
  final DateTime? issuedAt;

  /// The `email` claim, or `null` if absent.
  ///
  /// This is not a stable or unique identifier for the user: an issuer may
  /// reuse an address for a different user, and a user's address may change.
  /// Identify users by [issuer] and [subject] together instead; see
  /// [OpenID Connect Core 1.0 §5.7](https://openid.net/specs/openid-connect-core-1_0.html#ClaimStability).
  ///
  /// See [OpenID Connect Core 1.0 §5.1](https://openid.net/specs/openid-connect-core-1_0.html#StandardClaims).
  final String? email;

  /// Whether the `email_verified` claim is true, `false` if the claim is
  /// absent.
  ///
  /// See [OpenID Connect Core 1.0 §5.1](https://openid.net/specs/openid-connect-core-1_0.html#StandardClaims).
  final bool isEmailVerified;

  /// All claims in the token payload, including those that
  /// [JwtVerifier.verify] does not check, such as application-specific
  /// claims.
  ///
  /// The verified signature covers the whole payload.
  final Map<String, Object?> claims;

  VerifiedJwt._({
    required this.subject,
    required this.issuer,
    required this.audience,
    required this.expiry,
    required this.notBefore,
    required this.issuedAt,
    required this.email,
    required this.isEmailVerified,
    required this.claims,
  });
}

/// A verifier for RS256-signed JSON Web Tokens (JWTs).
///
/// Verifies the RS256 signature of an inbound token against the public keys
/// published at a JWKS endpoint, then checks the standard claims. Keys are
/// cached in memory and refreshed according to the endpoint's HTTP caching
/// headers, so steady-state verification performs no network I/O.
///
/// Example:
///
/// ```dart
/// final verifier = JwtVerifier(
///   jwksUri: Uri.https('www.googleapis.com', '/oauth2/v3/certs'),
///   // Google ID tokens use either form of the issuer.
///   issuers: {'https://accounts.google.com', 'accounts.google.com'},
///   audiences: {'https://my-service.example.com'},
/// );
/// final jwt = await verifier.verify(inboundToken);
/// ```
final class JwtVerifier {
  /// The default tolerance applied to `exp`, `nbf`, and `iat` comparisons.
  ///
  /// [RFC 7519 §4.1.4](https://datatracker.ietf.org/doc/html/rfc7519#section-4.1.4)
  /// says:
  /// > Implementers MAY provide for some small leeway, usually no more than
  /// > a few minutes, to account for clock skew.
  static const defaultClockSkewTolerance = Duration(minutes: 5);

  /// Accepted `iss` values, or `null` to skip the issuer check.
  final Set<String>? issuers;

  /// Accepted `aud` values, or `null` to skip the audience check.
  ///
  /// A token is accepted only if its `aud` claim names at least one audience
  /// and *every* audience it names is in this set.
  final Set<String>? audiences;

  /// How far the local clock may disagree with the token's timestamps.
  final Duration clockSkewTolerance;

  final JwksCache _jwksCache;
  final DateTime Function() _clock;

  /// Creates a verifier for tokens signed by the keys published at [jwksUri].
  ///
  /// [jwksUri] may serve a JWKS document or a legacy map from key ID to PEM
  /// certificate.
  ///
  /// If [issuers] is set, tokens whose `iss` claim is missing or not in the
  /// set are rejected. Google ID tokens may have either
  /// `https://accounts.google.com` or `accounts.google.com` as their issuer,
  /// so include both. Passing `null` disables the issuer check and accepts
  /// tokens with any or no `iss` claim from any issuer sharing the keys at
  /// [jwksUri]; pass `null` only if the issuer is checked elsewhere.
  ///
  /// If [audiences] is set, a token is accepted only if its `aud` claim
  /// names at least one audience and every audience it names is in the set,
  /// so a token that is also intended for another, untrusted service is
  /// rejected. Passing `null` disables the audience check, which removes an
  /// important defense against a token minted for a different service being
  /// replayed against this one (see
  /// [RFC 8725 §3.9](https://datatracker.ietf.org/doc/html/rfc8725#section-3.9));
  /// pass `null` only if the audience is genuinely checked elsewhere.
  ///
  /// [clockSkewTolerance] is how far the local clock may disagree with the
  /// token's timestamps: a token is accepted until [clockSkewTolerance] after
  /// its `exp`, and rejected if its `nbf` or `iat` is more than
  /// [clockSkewTolerance] in the future. Defaults to
  /// [defaultClockSkewTolerance].
  ///
  /// If provided, [clientFactory] is called each time the keys are fetched,
  /// and the [http.Client] it returns is closed afterwards, so it must return
  /// a new client on every call.
  JwtVerifier({
    required Uri jwksUri,
    required Set<String>? issuers,
    required Set<String>? audiences,
    this.clockSkewTolerance = defaultClockSkewTolerance,
    // We accept an `http.Client` factory rather than an `http.Client` because:
    // 1. If the client is borrowed then its lifetime has to be managed by the
    //    caller such that it outlives the verifier. Closing it early fails
    //    only at the next key refresh, which may be hours later.
    // 2. If the client is owned then the verifier needs a `close` method to
    //    close it.
    // 3. If the client is passed to `verify`, as `Credentials` does, then
    //    every caller has to supply a client that is rarely used.
    //
    // The keys are fetched only when the cache expires, typically every few
    // hours, so there is little value in trying to maintain a connection.
    FutureOr<http.Client> Function()? clientFactory,
    @visibleForTesting DateTime Function()? clock,
  }) : issuers = issuers == null ? null : Set.unmodifiable(issuers),
       audiences = audiences == null ? null : Set.unmodifiable(audiences),
       _clock = clock ?? DateTime.now,
       _jwksCache = JwksCache(
         uri: jwksUri,
         clientFactory: clientFactory,
         clock: clock,
       );

  /// The endpoint public keys are fetched from.
  Uri get jwksUri => _jwksCache.uri;

  /// Verifies that [rawToken] is a valid JSON Web Token (JWT).
  ///
  /// Validates the JWT according to:
  /// 1. [RFC 7519 §7.2](https://datatracker.ietf.org/doc/html/rfc7519#section-7.2)
  /// 2. [RFC 7515 §5.2](https://datatracker.ietf.org/doc/html/rfc7515#section-5.2)
  /// 3. [OpenID Connect Core 1.0 §3.1.3.7](https://openid.net/specs/openid-connect-core-1_0.html#IDTokenValidation)
  ///
  /// Throws a [JwtVerificationException] subclass if any check fails or if
  /// the public keys cannot be fetched or parsed.
  Future<VerifiedJwt> verify(String rawToken) async {
    final JwsParts parts;
    try {
      parts = JwsParts.parse(rawToken);
    } on FormatException catch (e) {
      throw MalformedJwtException(
        'The token is not a well-formed JWS: ${e.message}',
      );
    }

    // Pin the algorithm instead of dispatching on the token's own header,
    // which is what makes algorithm-confusion attacks possible. This also
    // rejects unsecured (`"alg": "none"`) tokens.
    final algorithm = parts.algorithm;
    if (algorithm == null) {
      throw UnsupportedJwtException(
        'The token has no "alg" (algorithm) header parameter.',
      );
    }
    if (algorithm != _requiredAlgorithm) {
      throw UnsupportedJwtException(
        'The token algorithm must be "$_requiredAlgorithm", '
        'but was "$algorithm".',
      );
    }

    // A token is invalid if its "crit" header parameter lists an extension
    // that the recipient doesn't support (RFC 7515 §4.1.11), and none are
    // supported.
    if (parts.header.containsKey('crit')) {
      throw UnsupportedJwtException(
        'The token has a "crit" (critical) header parameter, but no critical '
        'extensions are supported.',
      );
    }

    final keyId = parts.keyId;
    if (keyId == null) {
      throw UnsupportedJwtException(
        'The token has no "kid" (key ID) header parameter.',
      );
    }

    final key = await _jwksCache.lookupKey(keyId);
    if (key == null) {
      throw UnknownJwtKeyIdException(
        'The token "kid" ("$keyId") does not match any key published by '
        '$jwksUri. The signing keys may have rotated.',
      );
    }

    if (!await key.verifyBytes(parts.signature, parts.signedContent)) {
      throw InvalidJwtSignatureException('The token signature is invalid.');
    }

    // Only parse the claims once the signature shows that they come from the
    // issuer, as RFC 7519 §7.2 orders the steps.
    final Map<String, Object?> claims;
    try {
      claims = parts.decodeClaims();
    } on FormatException catch (e) {
      throw MalformedJwtClaimsException(
        'The token payload is not a JWT claims set: ${e.message}',
      );
    }

    return _verifyClaims(claims);
  }

  VerifiedJwt _verifyClaims(Map<String, Object?> payload) {
    final issuer = _stringClaim(payload, 'iss');
    final issuers = this.issuers;
    if (issuers != null) {
      if (issuer == null) {
        throw InvalidJwtIssuerException(
          'The token has no "iss" (issuer) claim, but one of '
          '${issuers.join(', ')} was expected.',
        );
      }
      if (!issuers.contains(issuer)) {
        throw InvalidJwtIssuerException(
          'The token "iss" (issuer) claim is "$issuer", but one of '
          '${issuers.join(', ')} was expected.',
        );
      }
    }

    final audience = _audienceList(payload['aud']);
    if (audiences case final audiences?
        when !_hasOnlyAllowedAudiences(audience, audiences)) {
      throw InvalidJwtAudienceException(
        'The token "aud" (audience) claim is ${payload['aud']}, but it must be '
        'one or more of ${audiences.join(', ')}.',
      );
    }

    // A token with no expiry would be valid forever, so treat it as invalid
    // rather than as unbounded.
    final expiry = _timestamp(payload, 'exp');
    if (expiry == null) {
      throw MalformedJwtClaimsException(
        'The token has no "exp" (expiration time) claim.',
      );
    }

    // Apply the tolerance to `now` rather than to the token's timestamps,
    // which may be at the limits of what [DateTime] can represent.
    final now = _clock();
    if (!now.subtract(clockSkewTolerance).isBefore(expiry)) {
      throw JwtExpiredException('The token expired at $expiry.');
    }

    final notBefore = _timestamp(payload, 'nbf');
    if (notBefore != null && now.add(clockSkewTolerance).isBefore(notBefore)) {
      throw JwtNotYetValidException(
        'The token is not valid before $notBefore.',
      );
    }

    final issuedAt = _timestamp(payload, 'iat');
    if (issuedAt != null && now.add(clockSkewTolerance).isBefore(issuedAt)) {
      throw JwtIssuedInFutureException(
        'The token was issued at $issuedAt, which is in the future.',
      );
    }

    final subject = _stringClaim(payload, 'sub');
    final email = _stringClaim(payload, 'email');

    // Accept a string as well as a boolean, as `getEmailVerified` in Java's
    // `GoogleIdToken.Payload` does.
    final isEmailVerified = switch (payload['email_verified']) {
      null => false,
      final bool value => value,
      final String value => value == 'true',
      final value => throw MalformedJwtClaimsException(
        'The token "email_verified" claim must be a boolean or a string, '
        'but was $value.',
      ),
    };

    return VerifiedJwt._(
      subject: subject,
      issuer: issuer,
      audience: List.unmodifiable(audience),
      expiry: expiry,
      notBefore: notBefore,
      issuedAt: issuedAt,
      email: email,
      isEmailVerified: isEmailVerified,
      claims: Map.unmodifiable(payload),
    );
  }

  /// Fetches the public keys and, if the fetch succeeds, replaces any cached
  /// keys.
  ///
  /// Calling this every time [verify] throws [UnknownJwtKeyIdException]
  /// would let anyone force a request to [jwksUri] for each token they send,
  /// just by using an arbitrary `kid`. Limit how often the keys are refreshed
  /// instead.
  ///
  /// Throws [JwtKeyFetchException] if the public keys cannot be fetched or
  /// parsed, in which case any cached keys are unchanged.
  Future<void> refreshKeys() => _jwksCache.refresh();
}
