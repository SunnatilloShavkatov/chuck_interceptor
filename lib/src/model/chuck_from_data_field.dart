class ChuckFormDataField {
  const new(this.name, this.value);

  factory fromJson(Map<String, dynamic> json) =>
      ChuckFormDataField(json['name'] as String? ?? '', json['value'] as String? ?? '');

  final String name;
  final String value;

  Map<String, dynamic> toJson() => {'name': name, 'value': value};
}
