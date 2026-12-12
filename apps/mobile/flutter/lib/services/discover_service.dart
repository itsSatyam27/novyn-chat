import 'api_service.dart';

class DiscoverService {
  Map<String, dynamic> _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  List<Map<String, dynamic>> _list(Object? value) => value is List
      ? value.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
      : <Map<String, dynamic>>[];

  Future<List<Map<String, dynamic>>> loadPosts() async {
    final response = await ApiService.discoverGet('/api/discover/posts');
    return _list(response['posts']);
  }

  Future<Map<String, dynamic>> createPost({
    required String text,
    String type = 'text',
    List<String> options = const <String>[],
  }) async {
    final response = await ApiService.discoverPost(
      '/api/discover/posts',
      body: <String, dynamic>{
        'type': type,
        'text': text,
        if (type == 'poll') 'options': options,
      },
    );
    return _map(response['post']);
  }

  Future<Map<String, dynamic>> toggleLike(String postId) async {
    return ApiService.discoverPost('/api/discover/posts/' + postId + '/like');
  }

  Future<Map<String, dynamic>> votePoll(String postId, int optionIndex) async {
    final response = await ApiService.discoverPost(
      '/api/discover/posts/' + postId + '/vote',
      body: <String, dynamic>{'optionIndex': optionIndex},
    );
    return _map(response['post']);
  }

  Future<List<Map<String, dynamic>>> loadComments(String postId) async {
    final response = await ApiService.discoverGet('/api/discover/posts/' + postId + '/comments');
    return _list(response['comments']);
  }

  Future<Map<String, dynamic>> addComment(String postId, String text) async {
    final response = await ApiService.discoverPost(
      '/api/discover/posts/' + postId + '/comments',
      body: <String, dynamic>{'text': text},
    );
    return _map(response['comment']);
  }

  Future<List<Map<String, dynamic>>> loadCommunities({String query = ''}) async {
    final path = query.trim().isEmpty
        ? '/api/discover/communities'
        : '/api/discover/communities?q=' + Uri.encodeQueryComponent(query.trim());
    final response = await ApiService.discoverGet(path);
    return _list(response['communities']);
  }

  Future<Map<String, dynamic>> createCommunity({
    required String name,
    required String description,
    required String category,
    required bool isPrivate,
  }) async {
    final response = await ApiService.discoverPost(
      '/api/discover/communities',
      body: <String, dynamic>{
        'name': name,
        'description': description,
        'category': category,
        'isPrivate': isPrivate,
      },
    );
    return <String, dynamic>{
      ..._map(response['community']),
      if (response['inviteCode'] != null) 'inviteCode': response['inviteCode'],
    };
  }

  Future<Map<String, dynamic>> updateCommunity({
    required String communityId,
    required String name,
    required String description,
    required String category,
    required bool isPrivate,
  }) async {
    final response = await ApiService.discoverPost(
      '/api/discover/communities/' + communityId + '/settings',
      body: <String, dynamic>{
        'name': name,
        'description': description,
        'category': category,
        'isPrivate': isPrivate,
      },
    );
    return <String, dynamic>{
      ..._map(response['community']),
      if (response['inviteCode'] != null) 'inviteCode': response['inviteCode'],
    };
  }

  Future<Map<String, dynamic>> joinCommunity(String communityId) async {
    final response = await ApiService.discoverPost(
      '/api/discover/communities/' + communityId + '/join',
    );
    return _map(response['community']);
  }

  Future<Map<String, dynamic>> leaveCommunity(String communityId) async {
    final response = await ApiService.discoverPost(
      '/api/discover/communities/' + communityId + '/leave',
    );
    return _map(response['community']);
  }

  Future<Map<String, dynamic>> joinPrivateCommunity(String inviteCode) async {
    final response = await ApiService.discoverPost(
      '/api/discover/communities/join-by-code',
      body: <String, dynamic>{'inviteCode': inviteCode},
    );
    return _map(response['community']);
  }

  Future<void> report({
    required String targetType,
    required String targetId,
    required String reason,
    String details = '',
  }) async {
    await ApiService.discoverPost(
      '/api/discover/reports',
      body: <String, dynamic>{
        'targetType': targetType,
        'targetId': targetId,
        'reason': reason,
        if (details.trim().isNotEmpty) 'details': details.trim(),
      },
    );
  }
}
