class QuotaUsageInDay {
  String date;
  int used;

  // Today's -1 is a pending aggregate, not a debit or a zero-height bar.
  bool get pending => used == -1;
  String get usageLabel => pending ? '待统计' : '$used';

  QuotaUsageInDay({required this.date, required this.used});

  Map<String, dynamic> toJson() => {'date': date, 'used': used};

  static QuotaUsageInDay fromJson(Map<String, dynamic> json) {
    return QuotaUsageInDay(date: json['date'], used: json['used']);
  }
}

class QuotaUsageDetailInDay {
  int used;
  String type;
  String createdAt;

  String get balanceChange => used < 0 ? '+${-used}' : '${-used}';

  QuotaUsageDetailInDay({
    required this.used,
    required this.type,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
    'used': used,
    'type': type,
    'created_at': createdAt,
  };

  static QuotaUsageDetailInDay fromJson(Map<String, dynamic> json) {
    return QuotaUsageDetailInDay(
      used: json['used'],
      type: json['type'],
      createdAt: json['created_at'],
    );
  }
}

class TrySignInResp {
  String token;
  bool exist;

  TrySignInResp({required this.token, required this.exist});

  Map<String, dynamic> toJson() => {'token': token, 'exist': exist};

  static TrySignInResp fromJson(Map<String, dynamic> json) {
    return TrySignInResp(token: json['token'], exist: json['exist']);
  }
}

class SignInResp {
  int id;
  String name;
  String? email;
  String? phone;
  String token;
  bool isNewUser;
  int reward;
  bool needBindPhone;

  SignInResp({
    required this.id,
    required this.name,
    this.email,
    required this.token,
    this.phone,
    this.isNewUser = false,
    this.reward = 0,
    this.needBindPhone = false,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'email': email,
    'phone': phone,
    'token': token,
    'is_new_user': isNewUser,
    'reward': reward,
    'need_bind_phone': needBindPhone,
  };

  static SignInResp fromJson(Map<String, dynamic> json) {
    return SignInResp(
      id: json['id'],
      name: json['name'],
      email: json['email'],
      phone: json['phone'],
      token: json['token'],
      isNewUser: json['is_new_user'] ?? false,
      reward: json['reward'] ?? 0,
      needBindPhone: json['need_bind_phone'] ?? false,
    );
  }
}

class Model {
  String id;
  String name;
  String shortName;
  String? description;
  String? priceInfo;
  bool isChat;
  bool isImage;
  bool disabled;
  String? avatarUrl;
  bool supportVision;
  bool recommend;
  bool supportReasoning;
  bool supportSearch;

  String category;
  String? tag;
  String? tagTextColor;
  String? tagBgColor;
  bool isNew;
  bool isDefault;

  bool userNoPermission;

  String get realModelId {
    return id.split(':').last;
  }

  Model({
    required this.id,
    required this.name,
    required this.shortName,
    required this.category,
    required this.isChat,
    required this.isImage,
    this.description,
    this.priceInfo,
    this.disabled = false,
    this.tag,
    this.avatarUrl,
    this.supportVision = false,
    this.recommend = false,
    this.supportReasoning = false,
    this.supportSearch = false,
    this.tagBgColor,
    this.tagTextColor,
    this.isNew = false,
    this.isDefault = false,
    this.userNoPermission = false,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'short_name': shortName,
    'description': description,
    'price_info': priceInfo,
    'category': category,
    'is_chat': isChat,
    'is_image': isImage,
    'disabled': disabled,
    'tag': tag,
    'avatar_url': avatarUrl,
    'support_vision': supportVision,
    'recommend': recommend,
    'support_reasoning': supportReasoning,
    'support_search': supportSearch,
    'tag_bg_color': tagBgColor,
    'tag_text_color': tagTextColor,
    'is_new': isNew,
    'is_default': isDefault,
    'user_no_permission': userNoPermission,
  };

  static Model fromJson(Map<String, dynamic> json) {
    return Model(
      id: json['id'],
      name: json['name'],
      shortName: json['short_name'] ?? json['name'],
      description: json['description'],
      priceInfo: json['price_info'],
      category: json['category'],
      isChat: json['is_chat'],
      isImage: json['is_image'],
      disabled: json['disabled'] ?? false,
      tag: json['tag'],
      avatarUrl: json['avatar_url'],
      supportVision: json['support_vision'] ?? false,
      recommend: json['recommend'] ?? false,
      supportReasoning: json['support_reasoning'] ?? false,
      supportSearch: json['support_search'] ?? false,
      tagBgColor: json['tag_bg_color'],
      tagTextColor: json['tag_text_color'],
      isNew: json['is_new'] ?? false,
      isDefault: json['is_default'] ?? false,
      userNoPermission: json['user_no_permission'] ?? false,
    );
  }
}

class UserExistenceResp {
  bool exist;
  String signInMethod;

  UserExistenceResp(this.exist, this.signInMethod);

  Map<String, dynamic> toJson() => {
    'exist': exist,
    'sign_in_method': signInMethod,
  };

  static UserExistenceResp fromJson(Map<String, dynamic> json) {
    return UserExistenceResp(json['exist'], json['sign_in_method']);
  }
}

class FreeModelCount {
  String model;
  String name;
  int leftCount;
  int maxCount;
  String? info;

  FreeModelCount({
    required this.model,
    required this.name,
    required this.leftCount,
    required this.maxCount,
    this.info,
  });

  Map<String, dynamic> toJson() => {
    'model': model,
    'name': name,
    'left_count': leftCount,
    'max_count': maxCount,
    'info': info,
  };

  static FreeModelCount fromJson(Map<String, dynamic> json) {
    return FreeModelCount(
      model: json['model'],
      name: json['name'] ?? json['model'],
      leftCount: json['left_count'] ?? 0,
      maxCount: json['max_count'] ?? 0,
      info: json['info'],
    );
  }
}
