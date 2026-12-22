/// Streams chat answers from your own backend into conversation snapshots.
///
/// Start with [RemoteConversationTransport]. The backend holds the provider
/// keys and runs the tools. This package sends the conversation and reads the
/// reply as a Vercel AI SDK UI message stream.
library;

export 'src/remote.dart';
