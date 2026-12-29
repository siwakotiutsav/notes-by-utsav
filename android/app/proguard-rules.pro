# Notes by Utsav - R8/ProGuard rules
-keep class com.utsav.notesbyutsav.** { *; }

# Keep Google ML Kit & Firebase classes
-keep class com.google.mlkit.** { *; }
-keep class com.google_mlkit_digital_ink_recognition.** { *; }
-keep class com.google_mlkit_text_recognition.** { *; }
-keep class com.google.firebase.** { *; }
-keep class com.google.android.gms.** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
