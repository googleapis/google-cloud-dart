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

  String get _name;

  @override
  String toString() => '$_name: $message';
}

/// Exception thrown when a token is not a well-formed JWS.
///
/// A token whose signature is valid but whose claims are malformed throws
/// [MalformedTokenClaimsException] instead.
final class MalformedTokenException extends TokenVerificationException {
  MalformedTokenException(super.message) : super._();

  @override
  String get _name => 'MalformedTokenException';
}

/// Exception thrown when a token's `alg` header parameter is missing,
/// unsupported, or does not match the required algorithm.
final class UnsupportedTokenAlgorithmException
    extends TokenVerificationException {
  UnsupportedTokenAlgorithmException(super.message) : super._();

  @override
  String get _name => 'UnsupportedTokenAlgorithmException';
}

/// Exception thrown when a token contains a `crit` (critical) header
/// parameter, which is unsupported.
final class UnsupportedTokenCriticalHeaderException
    extends TokenVerificationException {
  UnsupportedTokenCriticalHeaderException(super.message) : super._();

  @override
  String get _name => 'UnsupportedTokenCriticalHeaderException';
}

/// Exception thrown when a token header has no `kid` (key ID) parameter.
final class MissingTokenKeyIdException extends TokenVerificationException {
  MissingTokenKeyIdException(super.message) : super._();

  @override
  String get _name => 'MissingTokenKeyIdException';
}

/// Exception thrown when a token's `kid` (key ID) does not match any key
/// published by the key endpoint.
final class UnknownTokenKeyIdException extends TokenVerificationException {
  UnknownTokenKeyIdException(super.message) : super._();

  @override
  String get _name => 'UnknownTokenKeyIdException';
}

/// Exception thrown when public keys cannot be fetched or parsed from the key
/// endpoint.
///
/// This covers transport errors, non-200 HTTP responses, invalid or non-object
/// JSON responses, and key sets with no usable keys.
final class TokenKeyFetchException extends TokenVerificationException {
  /// The inner exception that caused this failure, if any.
  final Object? innerException;

  /// The stack trace of the inner exception, if any.
  final StackTrace? innerStackTrace;

  TokenKeyFetchException(
    super.message, {
    this.innerException,
    this.innerStackTrace,
  }) : super._();

  @override
  String get _name => 'TokenKeyFetchException';

  @override
  String toString() => innerException == null
      ? super.toString()
      : '${super.toString()} (caused by: $innerException)';
}

/// Exception thrown when token signature verification fails.
final class InvalidTokenSignatureException extends TokenVerificationException {
  InvalidTokenSignatureException(super.message) : super._();

  @override
  String get _name => 'InvalidTokenSignatureException';
}

/// Exception thrown when a token's signature is valid but its payload is not
/// a JWT claims set, or one of its claims has the wrong type or a value that
/// is out of range.
final class MalformedTokenClaimsException extends TokenVerificationException {
  MalformedTokenClaimsException(super.message) : super._();

  @override
  String get _name => 'MalformedTokenClaimsException';
}

/// Exception thrown when a token has no `exp` (expiration time) claim.
final class MissingTokenExpirationException extends TokenVerificationException {
  MissingTokenExpirationException(super.message) : super._();

  @override
  String get _name => 'MissingTokenExpirationException';
}

/// Exception thrown when a token's `exp` (expiration time) claim is in the
/// past beyond the configured clock skew tolerance.
final class TokenExpiredException extends TokenVerificationException {
  TokenExpiredException(super.message) : super._();

  @override
  String get _name => 'TokenExpiredException';
}

/// Exception thrown when a token's `iat` (issued at) claim is in the future
/// beyond the configured clock skew tolerance.
final class TokenIssuedInFutureException extends TokenVerificationException {
  TokenIssuedInFutureException(super.message) : super._();

  @override
  String get _name => 'TokenIssuedInFutureException';
}

/// Exception thrown when a token's `iss` (issuer) claim does not match any
/// expected issuer.
final class InvalidTokenIssuerException extends TokenVerificationException {
  InvalidTokenIssuerException(super.message) : super._();

  @override
  String get _name => 'InvalidTokenIssuerException';
}

/// Exception thrown when a token's `aud` (audience) claim does not match the
/// allowed audiences.
final class InvalidTokenAudienceException extends TokenVerificationException {
  InvalidTokenAudienceException(super.message) : super._();

  @override
  String get _name => 'InvalidTokenAudienceException';
}
