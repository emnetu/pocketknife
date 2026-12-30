import Foundation

/// The upscaling models the app offers, and nothing else. To add, swap or update one, change this file.
/// Every address names an exact version, and every file is checked against its checksum before it is used.
extension UpscaleModel {
    public static let curated: [UpscaleModel] = [
        UpscaleModel(
            id: "fast", name: "Fast", engine: "RealPLKSR", best: "Everyday pictures, and anything with text in it",
            family: .realPLKSR,
            files: [File("model", "fast.safetensors", 29_590_440, "9be0228f98156a100d6636d99b373ed2785b999723f9adc4cca504329ab157f2", nil)],
            memory: 8, held: Cost(start: 0.95, perMegapixel: 0.04), cost: Cost(start: 0.3, perMegapixel: 0.45),
            licence: "CC BY 4.0", credit: "Philip Hofmann", page: "https://huggingface.co/Phips/4xNomosWebPhoto_RealPLKSR"),
        UpscaleModel(
            id: "true", name: "True to original", engine: "SeedVR2 3B", best: "Faces and photos that must still look like themselves",
            family: .seedVR2,
            files: [
                File("transformer", "transformer-0.safetensors", 2_144_602_223, "17b5ba7b98cce5849b77abf0f78182266a922f5429df731e2582c378d1ad8e69", "https://huggingface.co/AbstractFramework/seedvr2-3b-4bit/resolve/9b2f6c3c1b1b4548c66f302ec5a4cd3cd9937eb5/transformer/0.safetensors"),
                File("transformer", "transformer-1.safetensors", 89_397_016, "bce838a79c4c65f524a0e2c26b2dd262246b440cf29448cde89f0653929f0928", "https://huggingface.co/AbstractFramework/seedvr2-3b-4bit/resolve/9b2f6c3c1b1b4548c66f302ec5a4cd3cd9937eb5/transformer/1.safetensors"),
                File("vae", "vae.safetensors", 498_312_006, "7c30b11c3b990cf7c3a91cac0556b27f31a56a9cb53280d2553151d6e2042209", "https://huggingface.co/AbstractFramework/seedvr2-3b-4bit/resolve/9b2f6c3c1b1b4548c66f302ec5a4cd3cd9937eb5/vae/0.safetensors"),
                File("prompt", "prompt.safetensors", 594_008, "d2e06cadb10f1f149b5aa781185b250eb60f0e64327f12efd17886cecc9c2984", "https://huggingface.co/mlx-community/SeedVR2-3B-mlx/resolve/46f851fe23b2a9fbefee6419b94e4fdf07b92965/pos_emb.safetensors"),
            ],
            memory: 16, held: Cost(start: 5.75, perMegapixel: 0.185), cost: Cost(start: 1, perMegapixel: 6.7),
            licence: "Apache 2.0", credit: "ByteDance Seed", page: "https://huggingface.co/AbstractFramework/seedvr2-3b-4bit"),
        UpscaleModel(
            id: "detail", name: "Most detail", engine: "Kandinsky ImageSR 2.0 Flash", best: "Small or soft pictures that need texture added",
            family: .kandinskyFlash,
            files: [
                File("transformer", "transformer.safetensors", 1_190_221_117, "3f67b51a37ecf65bd67ca929281e5e2fe927ecbf22e0473f9673ba0a71c2e76e", "https://huggingface.co/mflux-community/kandinsky-imagesr-2.0-flash-mflux-q4/resolve/9fb1e40cb65b696acc4ab859af3fdebfb2b33efb/transformer/0.safetensors"),
                File("vae", "vae.safetensors", 164_654_153, "a773f3d9eb41c4460270a1c08c1a23ab427c898a64fe9411c48bbe3c9e20950b", "https://huggingface.co/mflux-community/kandinsky-imagesr-2.0-flash-mflux-q4/resolve/9fb1e40cb65b696acc4ab859af3fdebfb2b33efb/vae/0.safetensors"),
            ],
            memory: 16, held: Cost(start: 4.3, perMegapixel: 0.215), cost: Cost(start: 1, perMegapixel: 6.6),
            licence: "MIT, with an Apache 2.0 part", credit: "Kandinsky Lab", page: "https://huggingface.co/mflux-community/kandinsky-imagesr-2.0-flash-mflux-q4"),
    ]

    /// What the inside of each larger kind looks like, whatever it was squeezed to. A model someone adds has to match one of these exactly.
    static let outlines: [Family: [String: String]] = [
        .seedVR2: ["transformer": "082d541bdcd54b490bb06546efa99da633e71c4cfa32344c1a8a381ba84438b5", "vae": "eb1d6405c1a72b21743779c98df2c165a8b925cca7c08f7c4686e942725e43b2"],
        .kandinskyFlash: ["transformer": "30acf037880a532e19bbff29015fd25f04e5588b8c7a14b785d9ae2e34cf9509", "vae": "edea6affd39b28fa60c45416fe95eb1dc1c06a7dffb4c1bea52e49e226feeb14"],
    ]
}
