import 'dart:io';

/// The HTTP client passes on an error of the secure connection, and one of the
/// socket while the answer arrives, as they are.
bool isIoConnectionError(Object error) =>
    error is SocketException || error is TlsException;
