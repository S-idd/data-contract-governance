package com.ideas.contracts.service;

final class ShadowInferenceException extends RuntimeException {
  private final String failureStage;
  private final String errorCode;
  private final String errorDetail;

  ShadowInferenceException(String failureStage, String message) {
    this(failureStage, message, null, null);
  }

  ShadowInferenceException(String failureStage, String message, Throwable cause) {
    super(message, cause);
    this.failureStage = failureStage;
    this.errorCode = null;
    this.errorDetail = null;
  }

  /**
   * A failure that carried the model service's {@code {"error":{"code","message"}}} envelope.
   * Both values must already be log-safe; either may be null.
   */
  ShadowInferenceException(
      String failureStage, String message, String errorCode, String errorDetail) {
    super(message);
    this.failureStage = failureStage;
    this.errorCode = errorCode;
    this.errorDetail = errorDetail;
  }

  String failureStage() {
    return failureStage;
  }

  /** Log-safe {@code error.code} from the model service's error envelope, or null. */
  String errorCode() {
    return errorCode;
  }

  /** Log-safe, truncated {@code error.message} from the error envelope, or null. */
  String errorDetail() {
    return errorDetail;
  }
}
