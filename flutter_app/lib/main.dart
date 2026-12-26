import 'package:flutter/material.dart';

import 'backend/backend_client.dart';
import 'theme.dart';
import 'ui/home_page.dart';

void main() {
  runApp(const DeepLiveCamApp());
}

class DeepLiveCamApp extends StatelessWidget {
  const DeepLiveCamApp({super.key, this.autoConnect = true, this.backendHost, this.backendPort});

  final bool autoConnect;
  final String? backendHost;
  final int? backendPort;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'HeimaoCam',
      debugShowCheckedModeBanner: false,
      theme: HcTheme.dark(),
      home: HomePage(
        client: BackendClient(
          autoConnect: autoConnect,
          host: backendHost,
          port: backendPort,
        ),
      ),
    );
  }
}
