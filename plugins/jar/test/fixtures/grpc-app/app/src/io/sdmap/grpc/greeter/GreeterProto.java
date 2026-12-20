// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.grpc.greeter;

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
            "\n\rgreeter.proto\022\023io.sdmap.greeter.v1\"\"\n\014" +
            "HelloRequest\022\022\n\004name\030\001 \001(\tR\004name\"&\n\nHell" +
            "oReply\022\030\n\007message\030\001 \001(\tR\007message2\330\002\n\007Gre" +
            "eter\022N\n\010SayHello\022!.io.sdmap.greeter.v1.H" +
            "elloRequest\032\037.io.sdmap.greeter.v1.HelloR" +
            "eply\022W\n\017StreamGreetings\022!.io.sdmap.greet" +
            "er.v1.HelloRequest\032\037.io.sdmap.greeter.v1" +
            ".HelloReply0\001\022T\n\014CollectNames\022!.io.sdmap" +
            ".greeter.v1.HelloRequest\032\037.io.sdmap.gree" +
            "ter.v1.HelloReply(\001\022N\n\004Chat\022!.io.sdmap.g",
            "reeter.v1.HelloRequest\032\037.io.sdmap.greete" +
            "r.v1.HelloReply(\0010\001B\'\n\025io.sdmap.grpc.gre" +
            "eterB\014GreeterProtoP\001b\006proto3"
        };
        descriptor = com.google.protobuf.Descriptors.FileDescriptor.internalBuildGeneratedFileFrom(
                descriptorData, new com.google.protobuf.Descriptors.FileDescriptor[] {});
    }
}
