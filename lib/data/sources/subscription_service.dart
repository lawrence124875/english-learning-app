import 'dart:async';
import 'package:flutter/services.dart' show PlatformException;
import 'package:purchases_flutter/purchases_flutter.dart';

/// 購買結果（v37）：使用者自己取消、付款處理中，和真正失敗要分開提示。
enum PurchaseOutcome { success, cancelled, pending, failed }

/// 訂閱付費狀態管理，包裝 RevenueCat SDK。
/// entitlement 識別碼統一用 "premium"，之後在 RevenueCat 後台
/// 設定訂閱方案時，記得把 Entitlement 也命名為 premium 以對應。
class SubscriptionService {
  static const _entitlementId = 'premium';

  /// 用編譯時期傳入的 API Key 初始化（見 CI 的 --dart-define），
  /// 避免把金鑰寫死在原始碼裡。
  static Future<void> initialize(String apiKey) async {
    if (apiKey.isEmpty) return;
    await Purchases.setLogLevel(LogLevel.info);
    await Purchases.configure(PurchasesConfiguration(apiKey));
    _configured = true;
  }

  static bool _configured = false;

  /// 訂閱狀態變動（到期、續訂、啟動時逾時後才拿到結果）時通知（v37）。
  /// 個人全解鎖版不監聽，永遠是 Premium。
  static void listen(void Function(bool premium) onChange) {
    if (_forcePremium || !_configured) return;
    try {
      Purchases.addCustomerInfoUpdateListener((info) {
        onChange(info.entitlements.active.containsKey(_entitlementId));
      });
    } catch (_) {}
  }

  /// 個人專屬編譯開關：只有透過另外那支「個人版建置」workflow 手動
  /// 觸發、明確傳入 FORCE_PREMIUM=true 時才會生效，一般正式上架用的
  /// 編譯流程完全不會用到這個旗標，預設是 false。
  static const _forcePremium =
      bool.fromEnvironment('FORCE_PREMIUM', defaultValue: false);

  /// 目前使用者是否為 Premium 訂閱戶。
  static Future<bool> isPremium() async {
    if (_forcePremium) return true;
    try {
      // 開機時 AppState.initialize() 會等這一步；Play 帳單服務或網路沒回應時
      // getCustomerInfo() 可能一直不回，畫面就會卡在轉圈圈。逾時先當免費版。
      final info = await Purchases.getCustomerInfo()
          .timeout(const Duration(seconds: 5));
      return info.entitlements.active.containsKey(_entitlementId);
    } catch (_) {
      return false;
    }
  }

  static Future<Offerings?> getOfferings() async {
    try {
      return await Purchases.getOfferings();
    } catch (_) {
      return null;
    }
  }

  static Future<PurchaseOutcome> purchase(Package package) async {
    try {
      final result = await Purchases.purchasePackage(package);
      return result.customerInfo.entitlements.active.containsKey(_entitlementId)
          ? PurchaseOutcome.success
          : PurchaseOutcome.failed;
    } on PlatformException catch (e) {
      switch (PurchasesErrorHelper.getErrorCode(e)) {
        case PurchasesErrorCode.purchaseCancelledError:
          return PurchaseOutcome.cancelled;
        case PurchasesErrorCode.paymentPendingError:
          return PurchaseOutcome.pending;
        case PurchasesErrorCode.productAlreadyPurchasedError:
          // 已經買過（例如重裝 App）：直接還原。
          return await restorePurchases()
              ? PurchaseOutcome.success
              : PurchaseOutcome.failed;
        default:
          return PurchaseOutcome.failed;
      }
    } catch (_) {
      return PurchaseOutcome.failed;
    }
  }

  static Future<bool> restorePurchases() async {
    try {
      final info = await Purchases.restorePurchases();
      return info.entitlements.active.containsKey(_entitlementId);
    } catch (_) {
      return false;
    }
  }
}
