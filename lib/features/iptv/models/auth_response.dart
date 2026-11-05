class AuthResponse {
  final int status;
  final String? authToken;
  final String? userId;
  final String? username;
  final String? email;
  final int? maxConnections;
  final List<String>? allowedOutputFormats;
  final int? serverTime;
  final String? message;

  AuthResponse({
    required this.status,
    this.authToken,
    this.userId,
    this.username,
    this.email,
    this.maxConnections,
    this.allowedOutputFormats,
    this.serverTime,
    this.message,
  });

  factory AuthResponse.fromJson(Map<String, dynamic> json) {
    return AuthResponse(
      status: json['status'] is int ? json['status'] as int : int.tryParse('${json['status']}') ?? 0,
      authToken: json['auth_token'] as String?,
      userId: json['user_id']?.toString(),
      username: json['username'] as String?,
      email: json['email'] as String?,
      maxConnections: json['max_connections'] is int ? json['max_connections'] as int : (json['max_connections'] != null ? int.tryParse('${json['max_connections']}') : null),
      allowedOutputFormats: json['allowed_output_formats'] is List ? List<String>.from(json['allowed_output_formats']) : null,
      serverTime: json['server_time'] is int ? json['server_time'] as int : (json['server_time'] != null ? int.tryParse('${json['server_time']}') : null),
      message: json['message'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'status': status,
        'auth_token': authToken,
        'user_id': userId,
        'username': username,
        'email': email,
        'max_connections': maxConnections,
        'allowed_output_formats': allowedOutputFormats,
        'server_time': serverTime,
        'message': message,
      };
}
