import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/app_container.dart';

/// 全局应用容器 provider（返回 main 中已初始化的单例）。
final appContainerProvider = Provider<AppContainer>((ref) {
  return AppContainer.instance;
});
