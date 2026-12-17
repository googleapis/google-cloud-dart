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

/// @docImport 'token_verifier.dart';
library;

import 'package:meta/meta.dart';

/// Exception thrown when a token fails verification.
///
/// This covers both tokens that are structurally or cryptographically invalid
/// and failures to obtain the public keys needed to check them. Callers should
/// not distinguish between the two when deciding whether to accept a request:
/// in either case the token has not been verified.
abstract final class TokenVerificationException implements Exception {
  /// The message explaining the failure.
  final String message;

  TokenVerificationException._(this.message);
}

/// Exception thrown when a token is not a well-formed JWS.
///
/// A token whose signature is valid but whose claims are malformed throws
/// [MalformedTokenClaimsException] instead.
final class MalformedTokenException extends TokenVerificationException {
  @internal
  MalformedTokenException(super.message) : super._();

  @override
  String toString() => 'MalformedTokenException: $message';
}

/// Exception thrown when a token's header does not meet the verifier's
/// requirements.
///
/// This covers an `alg` header parameter that is missing or is not the
/// required algorithm, a `crit` (critical) header parameter, and a missing
/// `kid` (key ID) header parameter.
final class UnsupportedTokenException extends TokenVerificationException {
  @internal
  UnsupportedTokenException(super.message) : super._();

  @override
  String toString() => 'UnsupportedTokenException: $message';
}

/// Exception thrown when a token's `kid` (key ID) does not match any key
/// published by the key endpoint.
///
/// Anyone can send a token with an arbitrary `kid`, so calling
/// [TokenVerifier.refreshKeys] every time this exception is thrown would let
/// a sender force a request to the key endpoint for each token. Limit how
/// often the keys are refreshed instead.
final class UnknownTokenKeyIdException extends TokenVerificationException {
  @internal
  UnknownTokenKeyIdException(super.message) : super._();

  @override
  String toString() => 'UnknownTokenKeyIdException: $message';
}

/// Exception thrown when public keys cannot be fetched or parsed from the key
/// endpoint.
///
/// This covers transport errors, non-200 HTTP responses, response bodies that
/// cannot be decoded using the charset of the response, invalid or non-object
/// JSON responses, and key sets with no usable keys.
final class TokenKeyFetchException extends TokenVerificationException {
  /// The exception thrown while requesting the keys, such as an
  /// `http.ClientException`.
  ///
  /// This is `null` when the failure is in the response instead: a non-200
  /// HTTP status, or a body that cannot be decoded or parsed.
  final Object? innerException;

  /// The stack trace of [innerException], or `null` if [innerException] is
  /// `null`.
  final StackTrace? innerStackTrace;

  @internal
  TokenKeyFetchException(
    super.message, {
    this.innerException,
    this.innerStackTrace,
  }) : super._();

  @override
  String toString() => innerException == null
      ? 'TokenKeyFetchException: $message'
      : 'TokenKeyFetchException: $message (caused by: $innerException)';
}

/// Exception thrown when token signature verification fails.
final class InvalidTokenSignatureException extends TokenVerificationException {
  @internal
  InvalidTokenSignatureException(super.message) : super._();

  @override
  String toString() => 'InvalidTokenSignatureException: $message';
}

/// Exception thrown when a token's signature is valid but its payload is not
/// a JWT claims set, one of its claims has the wrong type or a value that is
/// out of range, or it has no `exp` (expiration time) claim.
final class MalformedTokenClaimsException extends TokenVerificationException {
  @internal
  MalformedTokenClaimsException(super.message) : super._();

  @override
  String toString() => 'MalformedTokenClaimsException: $message';
}

/// Exception thrown when a token's `exp` (expiration time) claim is in the
/// past beyond the configured clock skew tolerance.
final class TokenExpiredException extends TokenVerificationException {
  @internal
  TokenExpiredException(super.message) : super._();

  @override
  String toString() => 'TokenExpiredException: $message';
}

/// Exception thrown when a token's `iat` (issued at) claim is in the future
/// beyond the configured clock skew tolerance.
final class TokenIssuedInFutureException extends TokenVerificationException {
  @internal
  TokenIssuedInFutureException(super.message) : super._();

  @override
  String toString() => 'TokenIssuedInFutureException: $message';
}

/// Exception thrown when a token's `iss` (issuer) claim is absent or does not
/// match any expected issuer.
final class InvalidTokenIssuerException extends TokenVerificationException {
  @internal
  InvalidTokenIssuerException(super.message) : super._();

  @override
  String toString() => 'InvalidTokenIssuerException: $message';
}

/// Exception thrown when a token's `aud` (audience) claim is absent or empty,
/// or names an audience that is not allowed.
///
/// A token that names a disallowed audience is rejected even if the token
/// also names an allowed one.
final class InvalidTokenAudienceException extends TokenVerificationException {
  @internal
  InvalidTokenAudienceException(super.message) : super._();

  @override
  String toString() => 'InvalidTokenAudienceException: $message';
}
