import 'dart:convert';

import '../storage/attachment_store.dart';

const mealPhotoEstimateSource = 'Photo estimate';

enum NutritionUnit {
  grams('g', 'Grams', _UnitKind.mass, 1),
  kilograms('kg', 'Kilograms', _UnitKind.mass, 1000),
  millilitres('mL', 'Millilitres', _UnitKind.volume, 1),
  litres('L', 'Litres', _UnitKind.volume, 1000),
  servings('servings', 'Servings', _UnitKind.servings, 1);

  const NutritionUnit(this.symbol, this.label, this._kind, this._scale);

  final String symbol;
  final String label;
  final _UnitKind _kind;
  final double _scale;

  bool isCompatibleWith(NutritionUnit other) => _kind == other._kind;

  double convert(double amount, NutritionUnit to) {
    if (!isCompatibleWith(to)) {
      throw const FormatException('These units measure different quantities.');
    }
    return _base(amount) / to._scale;
  }

  double _base(double amount) => amount * _scale;

  String format(double amount) =>
      '${formatNutritionNumber(amount)} ${this == servings && amount == 1 ? 'serving' : symbol}';
}

enum _UnitKind { mass, volume, servings }

enum Nutrient {
  energy('Energy', 'kcal'),
  protein('Protein', 'g'),
  carbohydrates('Carbs', 'g'),
  fat('Fat', 'g'),
  fibre('Fibre', 'g'),
  totalSugars('Total sugars', 'g'),
  calcium('Calcium', 'mg'),
  iron('Iron', 'mg'),
  magnesium('Magnesium', 'mg'),
  potassium('Potassium', 'mg'),
  sodium('Sodium', 'mg'),
  vitaminC('Vitamin C', 'mg'),
  vitaminD('Vitamin D', 'µg'),
  folate('Folate', 'µg'),
  vitaminB12('Vitamin B12', 'µg');

  const Nutrient(this.label, this.unit);

  final String label;
  final String unit;

  static const primary = [energy, protein, carbohydrates, fat];
  static final additional = List<Nutrient>.unmodifiable(
    values.skip(primary.length),
  );

  bool get isAdditional => index >= primary.length;

  double _massGrams(double amount) => switch (unit) {
    'g' => amount,
    'mg' => amount / 1000,
    'µg' => amount / 1000000,
    _ => throw StateError('This nutrient is not measured by mass.'),
  };
}

class NutritionValues {
  const NutritionValues({
    this.energyKcal,
    this.proteinGrams,
    this.carbsGrams,
    this.fatGrams,
  }) : details = const {};

  NutritionValues.detailed({
    this.energyKcal,
    this.proteinGrams,
    this.carbsGrams,
    this.fatGrams,
    Map<Nutrient, double> details = const {},
  }) : details = Map.unmodifiable(details) {
    if (this.details.entries.any(
      (entry) =>
          !entry.key.isAdditional || !entry.value.isFinite || entry.value < 0,
    )) {
      throw const FormatException('Check the additional nutrient amounts.');
    }
  }

  factory NutritionValues.fromJson(Map<String, dynamic> json) =>
      NutritionValues.detailed(
        energyKcal: _number(json['energyKcal']),
        proteinGrams: _number(json['proteinGrams']),
        carbsGrams: _number(json['carbsGrams']),
        fatGrams: _number(json['fatGrams']),
        details: _nutritionDetails(json['details']),
      );

  final double? energyKcal;
  final double? proteinGrams;
  final double? carbsGrams;
  final double? fatGrams;
  final Map<Nutrient, double> details;

  double? operator [](Nutrient nutrient) => switch (nutrient) {
    Nutrient.energy => energyKcal,
    Nutrient.protein => proteinGrams,
    Nutrient.carbohydrates => carbsGrams,
    Nutrient.fat => fatGrams,
    _ => details[nutrient],
  };

  Map<String, Object?> toJson() => {
    'energyKcal': energyKcal,
    'proteinGrams': proteinGrams,
    'carbsGrams': carbsGrams,
    'fatGrams': fatGrams,
    if (details.isNotEmpty)
      'details': {
        for (final nutrient in Nutrient.additional)
          if (details[nutrient] case final amount?)
            nutrient.name: {'amount': amount, 'unit': nutrient.unit},
      },
  };
}

class NutritionFood {
  NutritionFood({
    required this.id,
    required this.name,
    required this.referenceAmount,
    required this.referenceUnit,
    this.values = const NutritionValues(),
    this.source,
    this.estimated = false,
  }) {
    _requiredText(id, 'Food ID');
    _requiredText(name, 'Food name');
    _checkAmount(referenceAmount, referenceUnit);
    for (final nutrient in Nutrient.primary) {
      final value = values[nutrient];
      if (value != null && (!value.isFinite || value < 0)) {
        throw const FormatException(
          'Nutrition values must be nonnegative numbers.',
        );
      }
    }

    final base = referenceUnit._base(referenceAmount);
    final energy = values.energyKcal ?? 0;
    final macros =
        (values.proteinGrams ?? 0) +
        (values.carbsGrams ?? 0) +
        (values.fatGrams ?? 0);
    final bounds = switch (referenceUnit._kind) {
      _UnitKind.mass => (energy: base * 10, macros: base * 1.05),
      _UnitKind.volume => (energy: base * 30, macros: base * 3),
      _UnitKind.servings => (energy: base * 20000, macros: base * 5000),
    };
    if (energy > bounds.energy || macros > bounds.macros) {
      throw const FormatException(
        'Check the nutrition values and reference quantity.',
      );
    }
    if (values.details.entries.any(
      (entry) => entry.key._massGrams(entry.value) > bounds.macros,
    )) {
      throw const FormatException(
        'Check the nutrient units and reference quantity.',
      );
    }
    _checkMealTotals(energy, macros);
  }

  factory NutritionFood.fromJson(Map<String, dynamic> json) => NutritionFood(
    id: json['id'] as String,
    name: json['name'] as String,
    referenceAmount: _number(json['referenceAmount'])!,
    referenceUnit: NutritionUnit.values.byName(json['referenceUnit'] as String),
    values: NutritionValues.fromJson(json['values'] as Map<String, dynamic>),
    source: json['source'] as String?,
    estimated: json['estimated'] as bool? ?? false,
  );

  final String id;
  final String name;
  final double referenceAmount;
  final NutritionUnit referenceUnit;
  final NutritionValues values;
  final String? source;
  final bool estimated;

  @override
  bool operator ==(Object other) =>
      other is NutritionFood &&
      id == other.id &&
      name == other.name &&
      referenceAmount == other.referenceAmount &&
      referenceUnit == other.referenceUnit &&
      source == other.source &&
      estimated == other.estimated &&
      Nutrient.values.every(
        (nutrient) => values[nutrient] == other.values[nutrient],
      );

  @override
  int get hashCode => Object.hash(
    id,
    name,
    referenceAmount,
    referenceUnit,
    source,
    estimated,
    Object.hashAll(Nutrient.values.map((nutrient) => values[nutrient])),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'referenceAmount': referenceAmount,
    'referenceUnit': referenceUnit.name,
    'values': values.toJson(),
    if (source != null) 'source': source,
    if (estimated) 'estimated': true,
  };
}

class NutritionPortion {
  NutritionPortion({
    required this.food,
    required this.amount,
    required this.unit,
    this.estimated = false,
    this.minimumAmount,
    this.maximumAmount,
    this.estimateSource,
  }) {
    if (!unit.isCompatibleWith(food.referenceUnit)) {
      throw const FormatException('Use a unit compatible with the food label.');
    }
    _checkAmount(amount, unit);
    if (estimateSource case final source?) {
      _requiredText(source, 'Estimate source');
      if (!estimated || source.length > 512) {
        throw const FormatException('Check the portion estimate source.');
      }
    }
    final minimum = minimumAmount;
    final maximum = maximumAmount;
    if (minimum != null || maximum != null) {
      if (minimum == null || maximum == null) {
        throw const FormatException('Enter both ends of the portion range.');
      }
      _checkAmount(minimum, unit, allowZero: true);
      _checkAmount(maximum, unit);
      if (minimum > amount || maximum < amount) {
        throw const FormatException(
          'The portion range must include the entered amount.',
        );
      }
    }
    final scale = _scale(maximum ?? amount);
    final values = food.values;
    _checkMealTotals(
      (values.energyKcal ?? 0) * scale,
      ((values.proteinGrams ?? 0) +
              (values.carbsGrams ?? 0) +
              (values.fatGrams ?? 0)) *
          scale,
    );
    _checkDetailPortion(this, scale);
  }

  factory NutritionPortion.fromJson(Map<String, dynamic> json) =>
      NutritionPortion(
        food: NutritionFood.fromJson(json['food'] as Map<String, dynamic>),
        amount: _number(json['amount'])!,
        unit: NutritionUnit.values.byName(json['unit'] as String),
        estimated: json['estimated'] as bool? ?? false,
        minimumAmount: _number(json['minimumAmount']),
        maximumAmount: _number(json['maximumAmount']),
        estimateSource: json['estimateSource'] as String?,
      );

  // Keep a snapshot so editing a saved food doesn't rewrite the meal history.
  final NutritionFood food;
  final double amount;
  final NutritionUnit unit;
  final bool estimated;
  final double? minimumAmount;
  final double? maximumAmount;
  final String? estimateSource;

  double _scale(double quantity) =>
      unit._base(quantity) / food.referenceUnit._base(food.referenceAmount);

  Map<String, Object?> toJson() => {
    'food': food.toJson(),
    'amount': amount,
    'unit': unit.name,
    if (estimated) 'estimated': true,
    if (minimumAmount != null) 'minimumAmount': minimumAmount,
    if (maximumAmount != null) 'maximumAmount': maximumAmount,
    if (estimateSource != null) 'estimateSource': estimateSource,
  };
}

class NutritionMeal {
  NutritionMeal({
    required this.id,
    required this.name,
    required this.eatenAt,
    List<NutritionPortion> portions = const [],
    this.photo,
    this.draft = false,
  }) : portions = List.unmodifiable(portions) {
    _requiredText(id, 'Meal ID');
    _requiredText(name, 'Meal name');
    if (photo != null && photo!.format.kind != AttachmentKind.photo) {
      throw const FormatException('This attachment is not a meal photo.');
    }
    if (!draft && this.portions.isEmpty) {
      throw const FormatException('Add at least one food to save this meal.');
    }
    _checkPortionTotals(this.portions);
  }

  factory NutritionMeal.fromJson(Map<String, dynamic> json) => NutritionMeal(
    id: json['id'] as String,
    name: json['name'] as String,
    eatenAt: DateTime.parse(json['eatenAt'] as String),
    portions: _objects(json['portions'])
        .map(NutritionPortion.fromJson)
        .toList(),
    photo: json['photo'] == null
        ? null
        : AttachmentRef.fromJson(json['photo'] as Map<String, dynamic>),
    draft: json['draft'] as bool? ?? false,
  );

  final String id;
  final String name;
  final DateTime eatenAt;
  final List<NutritionPortion> portions;
  final AttachmentRef? photo;
  final bool draft;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'eatenAt': eatenAt.toUtc().toIso8601String(),
    'portions': [for (final portion in portions) portion.toJson()],
    if (photo != null) 'photo': photo!.toJson(),
    if (draft) 'draft': true,
  };
}

/// A batch of ingredient snapshots and the yield explicitly entered by the user.
class NutritionRecipe {
  NutritionRecipe({
    required this.id,
    required this.name,
    required this.servings,
    required List<NutritionPortion> ingredients,
    this.finishedWeightGrams,
  }) : ingredients = List.unmodifiable(ingredients) {
    _requiredText(id, 'Recipe ID');
    _requiredText(name, 'Recipe name');
    _checkAmount(servings, NutritionUnit.servings);
    if (finishedWeightGrams case final weight?) {
      _checkAmount(weight, NutritionUnit.grams);
    }
    if (ingredients.isEmpty) {
      throw const FormatException('Add at least one ingredient.');
    }
    _checkPortionTotals(this.ingredients);
  }

  factory NutritionRecipe.fromJson(Map<String, dynamic> json) =>
      NutritionRecipe(
        id: json['id'] as String,
        name: json['name'] as String,
        servings: _number(json['servings'])!,
        finishedWeightGrams: _number(json['finishedWeightGrams']),
        ingredients: _objects(json['ingredients'])
            .map(NutritionPortion.fromJson)
            .toList(),
      );

  final String id;
  final String name;
  final double servings;
  final double? finishedWeightGrams;
  final List<NutritionPortion> ingredients;

  List<NutritionPortion> portionsForServings(double amount) {
    _checkAmount(amount, NutritionUnit.servings);
    return _portionShare(amount / servings);
  }

  List<NutritionPortion> portionsForWeight(double grams) {
    final finishedWeight = finishedWeightGrams;
    if (finishedWeight == null) {
      throw const FormatException(
        'Enter the finished batch weight in the recipe.',
      );
    }
    _checkAmount(grams, NutritionUnit.grams);
    return _portionShare(grams / finishedWeight);
  }

  List<NutritionPortion> _portionShare(double scale) {
    if (scale == 1) return ingredients;
    final portions = [
      for (final portion in ingredients)
        NutritionPortion(
          food: portion.food,
          amount: portion.amount * scale,
          unit: portion.unit,
          minimumAmount: portion.minimumAmount == null
              ? null
              : portion.minimumAmount! * scale,
          maximumAmount: portion.maximumAmount == null
              ? null
              : portion.maximumAmount! * scale,
          estimated: true,
          estimateSource: 'Proportional share of saved recipe',
        ),
    ];
    _checkPortionTotals(portions);
    return List.unmodifiable(portions);
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'servings': servings,
    'finishedWeightGrams': ?finishedWeightGrams,
    'ingredients': [for (final portion in ingredients) portion.toJson()],
  };
}

class NutritionData {
  NutritionData({
    List<NutritionFood> foods = const [],
    List<NutritionMeal> meals = const [],
    List<NutritionRecipe> recipes = const [],
  }) : foods = List.unmodifiable(foods),
       meals = List.unmodifiable(meals),
       recipes = List.unmodifiable(recipes) {
    if ({for (final food in foods) food.id}.length != foods.length ||
        {for (final meal in meals) meal.id}.length != meals.length ||
        {for (final recipe in recipes) recipe.id}.length != recipes.length) {
      throw const FormatException('Duplicate nutrition record.');
    }
  }

  factory NutritionData.decode(String encoded) =>
      NutritionData.fromJson(jsonDecode(encoded) as Map<String, dynamic>);

  factory NutritionData.fromJson(Map<String, dynamic> json) {
    if (json['version'] != 1) {
      throw const FormatException('Unsupported nutrition version.');
    }
    return NutritionData(
      foods: _objects(json['foods']).map(NutritionFood.fromJson).toList(),
      meals: _objects(json['meals']).map(NutritionMeal.fromJson).toList(),
      recipes: _objects(json['recipes'] ?? const [])
          .map(NutritionRecipe.fromJson)
          .toList(),
    );
  }

  final List<NutritionFood> foods;
  final List<NutritionMeal> meals;
  final List<NutritionRecipe> recipes;

  NutritionData copyWith({
    List<NutritionFood>? foods,
    List<NutritionMeal>? meals,
    List<NutritionRecipe>? recipes,
  }) => NutritionData(
    foods: foods ?? this.foods,
    meals: meals ?? this.meals,
    recipes: recipes ?? this.recipes,
  );

  String encode() => jsonEncode(toJson());

  Map<String, Object?> toJson() => {
    'version': 1,
    'foods': [for (final food in foods) food.toJson()],
    'meals': [for (final meal in meals) meal.toJson()],
    if (recipes.isNotEmpty)
      'recipes': [for (final recipe in recipes) recipe.toJson()],
  };

  List<NutritionMeal> mealsFor(DateTime day) => [
    for (final meal in meals)
      if (_sameLocalDay(meal.eatenAt, day)) meal,
  ]..sort((a, b) => a.eatenAt.compareTo(b.eatenAt));

  Map<Nutrient, NutrientTotal> totalsFor(DateTime day) => nutritionTotals([
    for (final meal in mealsFor(day))
      if (!meal.draft) ...meal.portions,
  ]);
}

class NutrientTotal {
  const NutrientTotal({
    this.amount,
    this.minimum,
    this.maximum,
    this.partial = false,
    this.estimated = false,
    this.reportedPortions = 0,
    this.portionCount = 0,
  });

  final double? amount;
  final double? minimum;
  final double? maximum;
  final bool partial;
  final bool estimated;
  final int reportedPortions;
  final int portionCount;
}

Map<Nutrient, NutrientTotal> nutritionTotals(
  Iterable<NutritionPortion> portions, {
  Iterable<Nutrient> nutrients = Nutrient.values,
  int unresolvedPortions = 0,
}) {
  if (unresolvedPortions < 0) {
    throw ArgumentError.value(unresolvedPortions, 'unresolvedPortions');
  }
  final records = portions.toList();
  return {
    for (final nutrient in nutrients)
      nutrient: _sumNutrient(records, nutrient, unresolvedPortions),
  };
}

NutrientTotal _sumNutrient(
  List<NutritionPortion> portions,
  Nutrient nutrient,
  int unresolvedPortions,
) {
  var known = 0;
  var amount = 0.0;
  var minimum = 0.0;
  var maximum = 0.0;
  var estimated = false;
  var ranged = false;
  var unquantified = false;
  for (final portion in portions) {
    final value = portion.food.values[nutrient];
    if (value == null) continue;
    known++;
    amount += value * portion._scale(portion.amount);
    minimum += value * portion._scale(portion.minimumAmount ?? portion.amount);
    maximum += value * portion._scale(portion.maximumAmount ?? portion.amount);
    final portionHasRange = portion.minimumAmount != null;
    ranged |= portionHasRange;
    unquantified |=
        portion.food.estimated || (portion.estimated && !portionHasRange);
    estimated |= portion.food.estimated || portion.estimated || portionHasRange;
  }
  final count = portions.length + unresolvedPortions;
  final partial = known < count;
  final completeEnough = known > 0 && (!nutrient.isAdditional || !partial);
  final hasRange = completeEnough && ranged && !unquantified;
  return NutrientTotal(
    amount: completeEnough ? amount : null,
    partial: partial,
    estimated: estimated,
    minimum: hasRange ? minimum : null,
    maximum: hasRange ? maximum : null,
    reportedPortions: known,
    portionCount: count,
  );
}

String formatNutritionNumber(double value, {int decimals = 2}) {
  final fixed = value.toStringAsFixed(decimals);
  return decimals == 0 ? fixed : fixed.replaceFirst(RegExp(r'\.?0+$'), '');
}

var _serial = 0;

String newNutritionId() =>
    '${DateTime.now().microsecondsSinceEpoch}-${_serial++}';

bool _sameLocalDay(DateTime a, DateTime b) {
  final first = a.toLocal();
  final second = b.toLocal();
  return first.year == second.year &&
      first.month == second.month &&
      first.day == second.day;
}

void _requiredText(String text, String label) {
  if (text.trim().isEmpty) throw FormatException('$label is required.');
}

void _checkAmount(double amount, NutritionUnit unit, {bool allowZero = false}) {
  final base = unit._base(amount);
  final limit = unit == NutritionUnit.servings ? 1000 : 1000000;
  if (!base.isFinite || base < 0 || (!allowZero && base == 0) || base > limit) {
    throw const FormatException('Check the quantity and unit.');
  }
}

void _checkMealTotals(double energy, double macros) {
  if (!energy.isFinite ||
      !macros.isFinite ||
      energy > 100000 ||
      macros > 20000) {
    throw const FormatException('Check the portion size and nutrition values.');
  }
}

void _checkPortionTotals(Iterable<NutritionPortion> portions) {
  var maxEnergy = 0.0;
  var maxMacros = 0.0;
  final detailedGrams = <Nutrient, double>{};
  for (final portion in portions) {
    final factor = portion._scale(portion.maximumAmount ?? portion.amount);
    final values = portion.food.values;
    maxEnergy += (values.energyKcal ?? 0) * factor;
    maxMacros +=
        ((values.proteinGrams ?? 0) +
            (values.carbsGrams ?? 0) +
            (values.fatGrams ?? 0)) *
        factor;
    for (final entry in values.details.entries) {
      final grams = entry.key._massGrams(entry.value) * factor;
      detailedGrams.update(
        entry.key,
        (total) => total + grams,
        ifAbsent: () => grams,
      );
    }
  }
  _checkMealTotals(maxEnergy, maxMacros);
  if (detailedGrams.values.any((grams) => !_plausiblePortionGrams(grams))) {
    throw const FormatException('Check the portion size and nutrient units.');
  }
}

void _checkDetailPortion(NutritionPortion portion, double scale) {
  if (portion.food.values.details.entries.any(
    (entry) =>
        !_plausiblePortionGrams(entry.key._massGrams(entry.value) * scale),
  )) {
    throw const FormatException('Check the portion size and nutrient units.');
  }
}

bool _plausiblePortionGrams(double grams) => grams.isFinite && grams <= 20000;

Map<Nutrient, double> _nutritionDetails(Object? raw) {
  if (raw == null) return const {};
  if (raw is! Map<String, dynamic> || raw.length > Nutrient.additional.length) {
    throw const FormatException('Invalid additional nutrient records.');
  }
  final result = <Nutrient, double>{};
  for (final entry in raw.entries) {
    final nutrient = Nutrient.values.asNameMap()[entry.key];
    final record = entry.value;
    if (nutrient == null ||
        !nutrient.isAdditional ||
        record is! Map<String, dynamic> ||
        record.length != 2 ||
        record['unit'] != nutrient.unit ||
        record['amount'] == null) {
      throw const FormatException('Invalid nutrient amount or unit.');
    }
    result[nutrient] = _number(record['amount'])!;
  }
  return result;
}

double? _number(Object? value) {
  if (value == null) return null;
  if (value is! num || !value.isFinite) {
    throw const FormatException('Nutrition quantities must be finite numbers.');
  }
  return value.toDouble();
}

Iterable<Map<String, dynamic>> _objects(Object? list) =>
    (list as List<dynamic>).cast<Map<String, dynamic>>();
