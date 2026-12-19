# Notes by Utsav - R8/ProGuard rules
-keep class com.utsav.notesbyutsav.** { *; }

# Keep Google ML Kit & Firebase classes
-keep class com.google.mlkit.** { *; }
-keep class com.google.firebase.** { *; }
-keep class com.google.android.gms.** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
