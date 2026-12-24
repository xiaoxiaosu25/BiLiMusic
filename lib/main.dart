import 'app/startup.dart';

export 'app/startup.dart' show launchClient;
export 'app/startup_options.dart' show StartupOptions;

Future<void> main(List<String> args) => startClient(args);
