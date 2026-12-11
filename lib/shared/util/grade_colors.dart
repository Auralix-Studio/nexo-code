import 'package:flutter/material.dart';
import 'package:nexo/core/design/theme.dart';
import 'package:nexo/domain/passing_rule.dart';

/// Color semántico para una nota vigesimal según la regla de aprobación
/// vigente del estudiante ([PassingRule.current]).
Color gradeColor(num? n) {
  if (n == null) return NexoTheme.textMuted;
  if (n >= 14) return NexoTheme.success;
  if (n >= PassingRule.current.threshold) return NexoTheme.info;
  return NexoTheme.danger;
}
