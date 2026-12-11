class ChuckFormDataFile {
  const new(this.fileName, this.contentType, this.length);

  factory fromJson(Map<String, dynamic> json) =>
      ChuckFormDataFile(json['fileName'] as String?, json['contentType'] as String? ?? '', json['length'] as int? ?? 0);

  final int length;
  final String? fileName;
  final String contentType;

  Map<String, dynamic> toJson() => {'fileName': fileName, 'contentType': contentType, 'length': length};
}
