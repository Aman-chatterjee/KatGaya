import 'package:material_ui/material_ui.dart';

import '../core/session.dart';
import '../data/repository.dart';

class SessionScope extends InheritedNotifier<Session> {
  const SessionScope({super.key, required Session session, required super.child})
      : super(notifier: session);

  static Session of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SessionScope>()!.notifier!;

  static Session read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SessionScope>()!.notifier!;
}

/// Gives screens the open database; they rebuild after every write.
class RepoScope extends InheritedNotifier<Repository> {
  const RepoScope({super.key, required Repository repo, required super.child})
      : super(notifier: repo);

  static Repository of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RepoScope>()!.notifier!;

  static Repository read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<RepoScope>()!.notifier!;
}
