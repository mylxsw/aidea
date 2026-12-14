class NotifyMessage {
  int id;
  int articleId;
  String title;
  String content;
  String? type;
  DateTime? createdAt;

  NotifyMessage({
    required this.id,
    required this.title,
    required this.content,
    required this.articleId,
    this.type,
    this.createdAt,
  });

  factory NotifyMessage.fromJson(Map<String, dynamic> json) {
    return NotifyMessage(
      id: json['id'],
      articleId: json['article_id'] ?? json['id'],
      title: json['title'],
      content: json['content'],
      type: json['type'],
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'])
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'article_id': articleId,
      'title': title,
      'content': content,
      'type': type,
      'created_at': createdAt?.toIso8601String(),
    };
  }
}

class Article {
  int id;
  String title;
  String content;
  String? author;
  String? type;
  DateTime? createdAt;

  Article({
    required this.id,
    required this.title,
    required this.content,
    this.author,
    this.type,
    this.createdAt,
  });

  factory Article.fromJson(Map<String, dynamic> json) {
    return Article(
      id: json['id'],
      title: json['title'],
      content: json['content'],
      author: json['author'],
      type: json['type'],
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'])
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'content': content,
      'author': author,
      'type': type,
      'created_at': createdAt?.toIso8601String(),
    };
  }
}

enum PromotionEventClickButtonType {
  none,
  url,
  inAppRoute;

  static PromotionEventClickButtonType fromName(String typeName) {
    switch (typeName) {
      case 'url':
        return PromotionEventClickButtonType.url;
      case 'in_app_route':
        return PromotionEventClickButtonType.inAppRoute;
      default:
        return PromotionEventClickButtonType.none;
    }
  }

  String toName() {
    switch (this) {
      case PromotionEventClickButtonType.url:
        return 'url';
      case PromotionEventClickButtonType.inAppRoute:
        return 'in_app_route';
      default:
        return 'none';
    }
  }
}

class PromotionEvent {
  String? title;
  String content;
  PromotionEventClickButtonType clickButtonType;
  String? clickValue;
  String? clickButtonColor;
  String? backgroundImage;
  String? textColor;
  bool closeable;
  int? maxCloseDurationInDays;

  PromotionEvent({
    this.title,
    required this.content,
    required this.clickButtonType,
    this.clickValue,
    this.clickButtonColor,
    this.backgroundImage,
    this.textColor,
    required this.closeable,
    this.maxCloseDurationInDays,
  });

  Map<String, dynamic> toJson() => {
    'title': title,
    'content': content,
    'click_button_type': clickButtonType.toName(),
    'click_value': clickValue,
    'click_button_color': clickButtonColor,
    'background_image': backgroundImage,
    'text_color': textColor,
    'closeable': closeable,
    'max_close_duration_in_days': maxCloseDurationInDays,
  };

  static PromotionEvent fromJson(Map<String, dynamic> json) {
    return PromotionEvent(
      title: json['title'],
      content: json['content'],
      clickButtonType: PromotionEventClickButtonType.fromName(
        json['click_button_type'] ?? '',
      ),
      clickValue: json['click_value'],
      clickButtonColor: json['click_button_color'],
      backgroundImage: json['background_image'],
      textColor: json['text_color'],
      closeable: json['closeable'] ?? false,
      maxCloseDurationInDays: json['max_close_duration_in_days'],
    );
  }
}
