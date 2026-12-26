# The optional status methods are accessed by name for compatibility with the production AAR.
-keepclassmembers class io.nekohasekai.libbox.TailscaleEndpointStatus {
    public boolean getHasTransport();
    public *** getTransport();
}
-keepclassmembers class io.nekohasekai.libbox.TailscaleTransportStatus {
    public java.lang.String getConfiguredMode();
    public java.lang.String getAppliedMode();
    public java.lang.String getProfileID();
    public java.lang.String getProfileFingerprint();
    public boolean getApplied();
    public java.lang.String getLastError();
}
