// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package com.example.orders.api;

/**
 * Stands in for the outer class protoc generates: its descriptor is what
 * protoc embeds for proto/orders.proto (the serialized FileDescriptorProto, escaped
 * as protoc escapes it), the rest only what the gRPC code uses.
 */
public final class OrdersProto {
    private OrdersProto() {}

    public static com.google.protobuf.Descriptors.FileDescriptor getDescriptor() {
        return descriptor;
    }

    private static com.google.protobuf.Descriptors.FileDescriptor descriptor;

    static {
        java.lang.String[] descriptorData = {
            "\n\014orders.proto\022\016shop.orders.v1\"\315\001\n\021Place" +
            "OrderRequest\022\022\n\004item\030\001 \001(\tR\004item\022\022\n\004tags" +
            "\030\002 \003(\tR\004tags\022Q\n\nquantities\030\003 \003(\01321.shop." +
            "orders.v1.PlaceOrderRequest.QuantitiesEn" +
            "tryR\nquantities\032=\n\017QuantitiesEntry\022\020\n\003ke" +
            "y\030\001 \001(\tR\003key\022\024\n\005value\030\002 \001(\005R\005value:\0028\001\"!" +
            "\n\017GetOrderRequest\022\016\n\002id\030\001 \001(\tR\002id\"V\n\017Pla" +
            "ceOrderReply\022\016\n\002id\030\001 \001(\tR\002id\0223\n\006status\030\002" +
            " \001(\0162\033.shop.orders.v1.OrderStatusR\006statu" +
            "s*B\n\013OrderStatus\022\034\n\030ORDER_STATUS_UNSPECI" +
            "FIED\020\000\022\025\n\021ORDER_STATUS_OPEN\020\0012\256\001\n\014OrderS" +
            "ervice\022P\n\nPlaceOrder\022!.shop.orders.v1.Pl" +
            "aceOrderRequest\032\037.shop.orders.v1.PlaceOr" +
            "derReply\022L\n\010GetOrder\022\037.shop.orders.v1.Ge" +
            "tOrderRequest\032\037.shop.orders.v1.PlaceOrde" +
            "rReplyB\'\n\026com.example.orders.apiB\013Orders" +
            "ProtoP\001b\006proto3"
        };
        descriptor = com.google.protobuf.Descriptors.FileDescriptor.internalBuildGeneratedFileFrom(
                descriptorData, new com.google.protobuf.Descriptors.FileDescriptor[] {});
    }
}
