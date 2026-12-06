import 'package:flutter/widgets.dart';

/// Scope for the staff task views and their nested forms.
class TaskPresentation extends InheritedWidget {
  const TaskPresentation({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TaskPresentation>() != null;

  @override
  bool updateShouldNotify(TaskPresentation oldWidget) => false;
}
