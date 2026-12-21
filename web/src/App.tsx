import { lazy, Suspense } from "react";
import { HashRouter, Route, Routes, useLocation } from "react-router-dom";
import TabBar from "./components/TabBar";
import Home from "./pages/Home";
import Gallery from "./pages/Gallery";
import Detail from "./pages/Detail";
const Scan = lazy(() => import("./pages/Scan"));
const Editor = lazy(() => import("./pages/Editor"));
import Settings from "./pages/Settings";

function Shell() {
  const loc = useLocation();
  const hideTabs = loc.pathname.startsWith("/scan");
  return (
    <>
      <Suspense fallback={<div className="page center"><div className="spinner dark" /></div>}>
      <Routes>
        <Route path="/" element={<Home />} />
        <Route path="/memories" element={<Gallery />} />
        <Route path="/m/:id" element={<Detail />} />
        <Route path="/scan" element={<Scan />} />
        <Route path="/add" element={<Editor />} />
        <Route path="/edit/:id" element={<Editor />} />
        <Route path="/settings" element={<Settings />} />
      </Routes>
      </Suspense>
      {!hideTabs && <TabBar />}
    </>
  );
}

export default function App() {
  return (
    <HashRouter>
      <Shell />
    </HashRouter>
  );
}
