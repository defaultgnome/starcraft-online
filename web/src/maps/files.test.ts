import { expect, it } from "vitest";
import { isMapArtName, mapArtName } from "./files";

it("names an upload after its file, keeping a known image extension", () => {
  expect(mapArtName("Rocky Ground.PNG")).toBe("rocky_ground.png");
  expect(mapArtName("sand.jpeg")).toBe("sand.jpg");
  expect(mapArtName("dust.webp")).toBe("dust.webp");
  expect(mapArtName("anim.gif")).toBeNull();
  expect(mapArtName("!!!.png")).toBeNull();
});

it("accepts only flat image names, never a path", () => {
  expect(isMapArtName("rock_2.png")).toBe(true);
  expect(isMapArtName("rock.jpg")).toBe(true);
  expect(isMapArtName("../rock.png")).toBe(false);
  expect(isMapArtName("rock.svg")).toBe(false);
  expect(isMapArtName("con.png")).toBe(false);
  expect(isMapArtName("rock")).toBe(false);
});
