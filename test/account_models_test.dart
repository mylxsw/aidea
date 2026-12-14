import 'package:askaide/v3/account/keys.dart';
import 'package:askaide/v3/account/notification.dart';
import 'package:askaide/v3/account/payment.dart';
import 'package:askaide/v3/account/quota.dart';
import 'package:askaide/v3/account/responses.dart';
import 'package:askaide/v3/account/user.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('profile survives serialization with legacy password flag', () {
    final info = UserInfo.fromJson({
      'user': {'id': 3, 'email': 'me@example.org', 'invite_code': 'invite'},
      'quota': {'quota': 2000, 'used': 1000, 'rest': 1000},
      'control': {'is_set_pwd': true},
    });
    final copy = UserInfo.fromJson(info.toJson());
    expect(copy.user.displayName(), 'me@example.org');
    expect(copy.user.needBindPhone, isTrue);
    expect(copy.control.isSetPassword, isTrue);
    expect(copy.showInviteMessage, isTrue);
    expect(copy.quota.quotaPercent(), .5);
    expect(copy.quota.quotaString(), '2,000');
    expect(copy.quota.usedString(), '1,000');
    expect(copy.quota.quotaRemainString(), '1000');
    expect(UserInfo.empty().quota.quotaPercent(), 0);
  });
  test(
    'quota history preserves expiration and uses start as missing creation date',
    () {
      final quota = QuotaResp.fromJson({
        'total': 8,
        'details': [
          {
            'id': 1,
            'user_id': 2,
            'quota': 10,
            'rest': 8,
            'expired': false,
            'period_start_at': '2026-01-01',
            'period_end_at': '2027-01-01',
          },
        ],
      });
      final detail = QuotaResp.fromJson(quota.toJson()).details.single;
      expect(detail.createdAt, detail.periodStartAt);
      expect(detail.periodEndAt.year, 2027);
      expect(detail.rest, 8);
    },
  );
  test('products preserve fractional prices, currency and methods', () {
    final list = PaymentProducts.fromJson({
      'prefer_usd': true,
      'consume': [
        {
          'id': 'sku',
          'name': '试用',
          'quota': 50,
          'retail_price': 199,
          'retail_price_usd': 99,
          'expire_policy': 'month',
          'expire_policy_text': '月',
          'methods': ['wechat'],
        },
      ],
    });
    final rebuilt = PaymentProducts.fromJson(list.toJson());
    expect(rebuilt.preferUSD, isTrue);
    final product = rebuilt.consume.single;
    expect(product.retailPriceText, '¥1.99');
    expect(product.retailPriceUSDText, r'$0.99');
    expect(product.supportStripe, isFalse);
    expect(
      WechatPaymentCreatedResponse.fromJson(
        WechatPaymentCreatedResponse('order', true, codeUrl: 'link').toJson(),
      ).codeUrl,
      'link',
    );
    expect(
      StripePaymentCreatedResponse.fromJson(
        StripePaymentCreatedResponse('id', 'c', 'i', 'e', 'p', 'url').toJson(),
      ).proxyUrl,
      'url',
    );
  });
  test(
    'model capability flags, key expiry and notification actions round trip',
    () {
      final model = Model.fromJson({
        'id': 'vendor:chat',
        'name': 'Chat',
        'category': 'text',
        'is_chat': true,
        'is_image': false,
        'support_reasoning': true,
      });
      final copy = Model.fromJson(model.toJson());
      expect(copy.realModelId, 'chat');
      expect(copy.supportReasoning, isTrue);
      final key = UserAPIKey(
        id: 1,
        name: 'test',
        token: 'masked',
        status: 1,
        validBefore: DateTime.utc(2027),
      );
      expect(UserAPIKey.fromJson(key.toJson()).validBefore, key.validBefore);
      final message = NotifyMessage.fromJson({
        'id': 3,
        'content': '内容',
        'title': '标题',
      });
      expect(NotifyMessage.fromJson(message.toJson()).articleId, 3);
      for (final type in PromotionEventClickButtonType.values) {
        final event = PromotionEvent(
          content: '提醒',
          clickButtonType: type,
          closeable: true,
        );
        expect(PromotionEvent.fromJson(event.toJson()).clickButtonType, type);
      }
    },
  );
}
