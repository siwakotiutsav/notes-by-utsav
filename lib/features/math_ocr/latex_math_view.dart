import 'package:flutter/material.dart';

/// Clean pure-Flutter mathematical and physics LaTeX expression renderer.
/// Renders Greek symbols, operators, integrals, summations, vectors, fractions,
/// square roots, superscripts, and subscripts natively with zero breakage risk.
class LatexMathView extends StatelessWidget {
  const LatexMathView({
    super.key,
    required this.latex,
    this.fontSize = 18,
    this.color,
  });

  final String latex;
  final double fontSize;
  final Color? color;

  /// Converts standard LaTeX commands into high-clarity typographic Unicode
  /// mathematical notation for display and export.
  static String formatLatexToReadable(String input) {
    var out = input.trim();
    const replacements = <String, String>{
      r'\alpha': 'α',
      r'\beta': 'β',
      r'\gamma': 'γ',
      r'\delta': 'δ',
      r'\Delta': 'Δ',
      r'\epsilon': 'ε',
      r'\varepsilon': 'ε',
      r'\theta': 'θ',
      r'\Theta': 'Θ',
      r'\lambda': 'λ',
      r'\Lambda': 'Λ',
      r'\mu': 'μ',
      r'\nu': 'ν',
      r'\pi': 'π',
      r'\Pi': 'Π',
      r'\rho': 'ρ',
      r'\sigma': 'σ',
      r'\Sigma': 'Σ',
      r'\tau': 'τ',
      r'\phi': 'φ',
      r'\Phi': 'Φ',
      r'\psi': 'ψ',
      r'\Psi': 'Ψ',
      r'\omega': 'ω',
      r'\Omega': 'Ω',
      r'\hbar': 'ℏ',
      r'\infty': '∞',
      r'\partial': '∂',
      r'\nabla': '∇',
      r'\int': '∫',
      r'\iint': '∬',
      r'\oint': '∮',
      r'\sum': '∑',
      r'\prod': '∏',
      r'\sqrt': '√',
      r'\pm': '±',
      r'\mp': '∓',
      r'\times': '×',
      r'\cdot': '·',
      r'\div': '÷',
      r'\neq': '≠',
      r'\approx': '≈',
      r'\equiv': '≡',
      r'\leq': '≤',
      r'\geq': '≥',
      r'\ll': '≪',
      r'\gg': '≫',
      r'\propto': '∝',
      r'\rightarrow': '→',
      r'\leftarrow': '←',
      r'\Rightarrow': '⇒',
      r'\Leftrightarrow': '⇔',
      r'\forall': '∀',
      r'\exists': '∃',
      r'\in': '∈',
      r'\notin': '∉',
      r'\subset': '⊂',
      r'\cup': '∪',
      r'\cap': '∩',
      r'\degree': '°',
      r'\vec': '→',
    };
    replacements.forEach((k, v) {
      out = out.replaceAll(k, v);
    });

    // Convert \frac{a}{b} -> (a)/(b)
    final fracRegex = RegExp(r'\\frac\{([^{}]+)\}\{([^{}]+)\}');
    while (fracRegex.hasMatch(out)) {
      out = out.replaceAllMapped(fracRegex, (m) => '(${m[1]}) / (${m[2]})');
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final textColor = color ?? Theme.of(context).colorScheme.onSurface;
    final formatted = formatLatexToReadable(latex);

    // Render \frac{num}{den} visually stacked when present at top level.
    final simpleFrac = RegExp(r'^\\frac\{([^{}]+)\}\{([^{}]+)\}$').firstMatch(latex.trim());
    if (simpleFrac != null) {
      final numText = formatLatexToReadable(simpleFrac.group(1)!);
      final denText = formatLatexToReadable(simpleFrac.group(2)!);
      return IntrinsicWidth(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              numText,
              style: TextStyle(
                fontSize: fontSize * 0.9,
                fontFamily: 'serif',
                color: textColor,
              ),
            ),
            Container(
              height: 1.4,
              margin: const EdgeInsets.symmetric(vertical: 2),
              color: textColor,
            ),
            Text(
              denText,
              style: TextStyle(
                fontSize: fontSize * 0.9,
                fontFamily: 'serif',
                color: textColor,
              ),
            ),
          ],
        ),
      );
    }

    return RichText(
      text: TextSpan(
        children: _buildStyledSpans(formatted, fontSize, textColor),
      ),
    );
  }

  List<InlineSpan> _buildStyledSpans(
    String expr,
    double size,
    Color textColor,
  ) {
    final spans = <InlineSpan>[];
    final baseStyle = TextStyle(
      fontSize: size,
      fontFamily: 'serif',
      fontStyle: FontStyle.italic,
      color: textColor,
      height: 1.3,
    );

    int i = 0;
    while (i < expr.length) {
      if ((expr[i] == '^' || expr[i] == '_') && i + 1 < expr.length) {
        final isSuper = expr[i] == '^';
        String token;
        if (expr[i + 1] == '{') {
          final close = expr.indexOf('}', i + 2);
          if (close != -1) {
            token = expr.substring(i + 2, close);
            i = close + 1;
          } else {
            token = expr.substring(i + 2);
            i = expr.length;
          }
        } else {
          token = expr[i + 1];
          i += 2;
        }
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Transform.translate(
            offset: Offset(0, isSuper ? -size * 0.28 : size * 0.22),
            child: Text(
              token,
              style: baseStyle.copyWith(fontSize: size * 0.7),
            ),
          ),
        ));
      } else {
        final start = i;
        while (i < expr.length && expr[i] != '^' && expr[i] != '_') {
          i++;
        }
        spans.add(TextSpan(text: expr.substring(start, i), style: baseStyle));
      }
    }
    return spans;
  }
}

/// Curated academic, physics, calculus, and linear algebra symbol palette.
class ScientificSymbols {
  ScientificSymbols._();

  static const List<Map<String, String>> categories = [
    {'label': 'α', 'latex': r'\alpha'},
    {'label': 'β', 'latex': r'\beta'},
    {'label': 'γ', 'latex': r'\gamma'},
    {'label': 'Δ', 'latex': r'\Delta'},
    {'label': 'θ', 'latex': r'\theta'},
    {'label': 'λ', 'latex': r'\lambda'},
    {'label': 'μ', 'latex': r'\mu'},
    {'label': 'π', 'latex': r'\pi'},
    {'label': 'σ', 'latex': r'\sigma'},
    {'label': 'ψ', 'latex': r'\psi'},
    {'label': 'ω', 'latex': r'\omega'},
    {'label': 'Ω', 'latex': r'\Omega'},
    {'label': 'ℏ', 'latex': r'\hbar'},
    {'label': '∂', 'latex': r'\partial'},
    {'label': '∇', 'latex': r'\nabla'},
    {'label': '∫', 'latex': r'\int_{a}^{b}'},
    {'label': '∑', 'latex': r'\sum_{i=1}^{n}'},
    {'label': '√', 'latex': r'\sqrt{x}'},
    {'label': 'a/b', 'latex': r'\frac{a}{b}'},
    {'label': '±', 'latex': r'\pm'},
    {'label': '≈', 'latex': r'\approx'},
    {'label': '≤', 'latex': r'\leq'},
    {'label': '≥', 'latex': r'\geq'},
    {'label': '∞', 'latex': r'\infty'},
    {'label': '→', 'latex': r'\rightarrow'},
  ];

  static const List<Map<String, String>> physicsFormulas = [
    {'name': 'Newton Second Law', 'latex': r'F = m \cdot a'},
    {'name': 'Mass-Energy', 'latex': r'E = m c^2'},
    {'name': 'Schrödinger Equation', 'latex': r'i \hbar \frac{\partial \psi}{\partial t} = \hat{H} \psi'},
    {'name': 'Maxwell Gauss Law', 'latex': r'\nabla \cdot E = \frac{\rho}{\varepsilon_0}'},
    {'name': 'Quadratic Formula', 'latex': r'x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}'},
    {'name': 'Euler Identity', 'latex': r'e^{i\pi} + 1 = 0'},
    {'name': 'Ideal Gas Law', 'latex': r'P V = n R T'},
    {'name': 'Kinetic Energy', 'latex': r'K = \frac{1}{2} m v^2'},
    {'name': 'Wave Velocity', 'latex': r'v = f \lambda'},
    {'name': 'Heisenberg Uncertainty', 'latex': r'\Delta x \cdot \Delta p \geq \frac{\hbar}{2}'},
  ];
}
