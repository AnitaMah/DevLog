/// The outcome of a repository operation: either [Ok] with the value, or
/// [Err] with a [RepositoryError]. Lets a repository hand back a failure
/// (an unknown moduleId, a missing session, a corrupted key migration) as
/// data the caller has to look at, instead of a thrown exception a caller
/// can forget to catch.
sealed class Result<T> {
  const Result();

  bool get isOk => this is Ok<T>;
  bool get isErr => this is Err<T>;

  /// The success value, or null on [Err].
  T? get valueOrNull => switch (this) {
        Ok<T>(value: final v) => v,
        Err<T>() => null,
      };

  /// The error, or null on [Ok].
  RepositoryError? get errorOrNull => switch (this) {
        Ok<T>() => null,
        Err<T>(error: final e) => e,
      };

  /// Runs [ok] or [err] depending on which variant this is - the normal way
  /// to consume a [Result] without a manual `is`/switch at the call site.
  R when<R>({
    required R Function(T value) ok,
    required R Function(RepositoryError error) err,
  }) =>
      switch (this) {
        Ok<T>(value: final v) => ok(v),
        Err<T>(error: final e) => err(e),
      };
}

class Ok<T> extends Result<T> {
  const Ok(this.value);
  final T value;
}

class Err<T> extends Result<T> {
  const Err(this.error);
  final RepositoryError error;
}

/// A repository failure: a human-readable [message] plus the original
/// [cause] (an exception/error), when there was one, so nothing is lost by
/// wrapping it rather than letting it propagate directly.
class RepositoryError {
  const RepositoryError(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => cause == null ? message : '$message ($cause)';
}
