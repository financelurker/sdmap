// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.grpc.greeter;

/**
 * Stands in for the outer class protoc generates: its descriptor is what
 * protoc embeds for proto/greeter.proto (the serialized FileDescriptorProto, escaped
 * as protoc escapes it), the rest only what the gRPC code uses.
 */
public final class GreeterProto {
    private GreeterProto() {}

    public static com.google.protobuf.Descriptors.FileDescriptor getDescriptor() {
        return descriptor;
    }

    private static com.google.protobuf.Descriptors.FileDescriptor descriptor;

    static {
        java.lang.String[] descriptorData = {
            "\n\rgreeter.proto\022\016sdm.greeter.v1\"\"\n\014Hello" +
            "Request\022\022\n\004name\030\001 \001(\tR\004name\"&\n\nHelloRepl" +
            "y\022\030\n\007message\030\001 \001(\tR\007message2\260\002\n\007Greeter\022" +
            "D\n\010SayHello\022\034.sdm.greeter.v1.HelloReques" +
            "t\032\032.sdm.greeter.v1.HelloReply\022M\n\017StreamG" +
            "reetings\022\034.sdm.greeter.v1.HelloRequest\032\032" +
            ".sdm.greeter.v1.HelloReply0\001\022J\n\014CollectN" +
            "ames\022\034.sdm.greeter.v1.HelloRequest\032\032.sdm" +
            ".greeter.v1.HelloReply(\001\022D\n\004Chat\022\034.sdm.g" +
            "reeter.v1.HelloRequest\032\032.sdm.greeter.v1." +
            "HelloReply(\0010\001B&\n\024org.sdm.grpc.greeterB\014" +
            "GreeterProtoP\001b\006proto3"
        };
        descriptor = com.google.protobuf.Descriptors.FileDescriptor.internalBuildGeneratedFileFrom(
                descriptorData, new com.google.protobuf.Descriptors.FileDescriptor[] {});
    }
}
