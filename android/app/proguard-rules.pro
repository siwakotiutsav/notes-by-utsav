# Notes by Utsav - R8/ProGuard rules
-keep class com.utsav.notesbyutsav.** { *; }

# Keep Google ML Kit (Digital Ink & Text Recognition), Commons bridge & Firebase
-keep class com.google.mlkit.** { *; }
-keep class com.google_mlkit_commons.** { *; }
-keep class com.google_mlkit_digital_ink_recognition.** { *; }
-keep class com.google_mlkit_text_recognition.** { *; }
-keep class com.google.firebase.** { *; }
-keep class com.google.android.gms.** { *; }
-keep class com.google.android.datatransport.** { *; }

# Crucial for R8 full mode: keep ML Kit / Firebase ComponentRegistrars & JNI bindings
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    public <init>();
}
-keepclasseswithmembers class * {
    native <methods>;
}
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod

-dontwarn com.google.mlkit.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
