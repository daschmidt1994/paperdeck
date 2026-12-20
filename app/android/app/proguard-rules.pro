# Paperdeck release ProGuard / R8 rules
# 
# Keep all generated Flutter and platform code intact.
# If a crash appears due to over-aggressive shrinking, add per-plugin keep rules.

# --- Flutter Engine -----------------------------------------------------------
-keep class io.flutter.** { *; }
-keep class androidx.lifecycle.** { *; }

# --- Dio (HTTP client) --------------------------------------------------------
-keepattributes Signature, InnerClasses, EnclosingMethod
-keep interface dio.** { *; }
-dontwarn dio.**

# --- SQFlite / SQLite ---------------------------------------------------------
-keep class com.tekartik.sqflite.** { *; }
-dontwarn com.tekartik.**

# --- Firebase Messaging & Core ------------------------------------------------
-keep class com.google.firebase.** { *; }
-dontwarn com.google.firebase.**
-keep class com.google.android.gms.** { *; }
-dontwarn com.google.android.gms.**

# --- Local Authentication ----------------------------------------------------
-keep class dev.curd.local_auth_darwin.** { *; }
-keep class com.example.local_auth.** { *; }

# --- PDFrx / iText ----------------------------------------------------------
-keep class com.itextpdf.** { *; }
-keep class org.pdfium.** { *; }

# --- Share Plus ---------------------------------------------------------------
-keep class dev.fluttercommunity.plus.share.** { *; }

# --- General: do not strip reflection fields -----------------------------------
-keepclassmembers class * {
    @android.annotation.AnimRes <fields>;
}
-keepclassmembers class * {
    @android.annotation.AttrRes <fields>;
}
