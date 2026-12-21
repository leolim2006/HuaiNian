import { NavLink } from "react-router-dom";
import { HomeIcon, ScanIcon, StackIcon } from "./Icons";

export default function TabBar() {
  const cls = ({ isActive }: { isActive: boolean }) => (isActive ? "on" : "");
  return (
    <nav className="tabbar">
      <NavLink to="/" end className={cls}><HomeIcon />Home</NavLink>
      <NavLink to="/scan" className={cls}><ScanIcon />Scan</NavLink>
      <NavLink to="/memories" className={cls}><StackIcon />Memories</NavLink>
    </nav>
  );
}
