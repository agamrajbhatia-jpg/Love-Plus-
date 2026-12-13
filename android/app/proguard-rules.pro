# Flutter Proguard Rules
-keep class com.android.billingclient.api.** { *; }
-dontwarn com.android.billingclient.api.**

# Firebase Auth, Google Sign-In & Play Services
-keep class com.google.android.gms.** { *; }
-keep class com.google.firebase.auth.** { *; }
-keep class io.flutter.plugins.googlesignin.** { *; }
-dontwarn com.google.android.gms.**

# HomeWidget & AppWidget Providers
-keep class es.antonborri.home_widget.** { *; }
-keep class com.agam.loveplus.StatusWidgetProvider { *; }
-keep class com.agam.loveplus.ScribbleWidgetProvider { *; }
-dontwarn es.antonborri.home_widget.**

